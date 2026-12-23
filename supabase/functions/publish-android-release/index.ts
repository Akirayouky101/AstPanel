import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { readApkMetadata } from "../../../Admin/apk-metadata.js";

const APP_ID = "it.zgimpianti.dipendenti";
const BUCKET = "android-releases";
const MAX_APK_BYTES = 157_286_400;
const corsHeaders = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function envKey(jsonName: string, legacyName: string): string {
    const collection = Deno.env.get(jsonName);
    if (collection) {
        const keys = JSON.parse(collection) as Record<string, string>;
        if (keys.default) return keys.default;
    }
    const legacy = Deno.env.get(legacyName);
    if (legacy) return legacy;
    throw new Error(`Missing server configuration: ${jsonName}`);
}

function respond(body: Record<string, unknown>, status = 200): Response {
    return Response.json(body, { status, headers: corsHeaders });
}

Deno.serve(async request => {
    if (request.method === "OPTIONS") return new Response(null, { headers: corsHeaders });
    if (request.method !== "POST") return respond({ error: "Metodo non supportato." }, 405);

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    if (!supabaseUrl) return respond({ error: "Servizio non configurato." }, 500);

    const accessToken = request.headers.get("Authorization")?.match(/^Bearer\s+(.+)$/i)?.[1];
    if (!accessToken) return respond({ error: "Sessione non valida." }, 401);

    try {
        const publishableKey = envKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
        const secretKey = envKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
        const authClient = createClient(supabaseUrl, publishableKey, {
            auth: { persistSession: false, autoRefreshToken: false },
        });
        const { data: { user }, error: authError } = await authClient.auth.getUser(accessToken);
        if (authError || !user) return respond({ error: "Sessione non valida." }, 401);

        const admin = createClient(supabaseUrl, secretKey, {
            auth: { persistSession: false, autoRefreshToken: false },
        });
        const { data: profile, error: profileError } = await admin.from("users")
            .select("id,ruolo,stato").eq("auth_id", user.id).maybeSingle();
        if (profileError) throw new Error("Profile lookup failed");
        if (!profile || profile.ruolo?.toLowerCase() !== "tecnico" || profile.stato?.toLowerCase() !== "attivo") {
            return respond({ error: "Pubblicazione riservata al ruolo Tecnico attivo." }, 403);
        }

        let payload: Record<string, unknown>;
        try {
            payload = await request.json();
        } catch {
            return respond({ error: "Richiesta non valida." }, 400);
        }

        const versionCode = payload.version_code;
        const versionName = payload.version_name;
        const sha256 = payload.sha256;
        const apkPath = payload.apk_path;
        if (payload.application_id !== APP_ID || !Number.isSafeInteger(versionCode) ||
            (versionCode as number) < 1 || typeof versionName !== "string" ||
            !/^[0-9A-Za-z._+-]{1,40}$/.test(versionName) || typeof sha256 !== "string" ||
            !/^[a-f0-9]{64}$/.test(sha256) || typeof apkPath !== "string" ||
            apkPath !== `releases/${APP_ID}/${versionCode}/release.apk`) {
            return respond({ error: "Dati release non validi." }, 400);
        }

        const { data: current, error: currentError } = await admin.from("android_app_releases")
            .select("version_code").eq("application_id", APP_ID).maybeSingle();
        if (currentError) throw new Error("Current release lookup failed");
        if (current && versionCode <= current.version_code) {
            return respond({ error: `La nuova versione deve superare la ${current.version_code}.` }, 409);
        }

        const { data: apk, error: downloadError } = await admin.storage.from(BUCKET).download(apkPath);
        if (downloadError || !apk) return respond({ error: "APK non trovato nello storage." }, 404);
        if (apk.size < 1 || apk.size > MAX_APK_BYTES) return respond({ error: "Dimensione APK non valida." }, 400);
        let metadata;
        try {
            metadata = await readApkMetadata(apk);
        } catch (error) {
            return respond({ error: error instanceof Error ? error.message : "Manifest APK non valido." }, 400);
        }
        if (metadata.applicationId !== APP_ID || metadata.versionCode !== versionCode ||
            metadata.versionName !== versionName) {
            return respond({ error: "La versione dichiarata non corrisponde a quella contenuta nell'APK." }, 400);
        }
        const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", await apk.arrayBuffer()));
        const actualHash = Array.from(digest, value => value.toString(16).padStart(2, "0")).join("");
        if (actualHash !== sha256) return respond({ error: "Verifica SHA-256 non riuscita." }, 400);

        const { error: publishError } = await admin.from("android_app_releases").upsert({
            application_id: APP_ID,
            version_code: versionCode,
            version_name: versionName,
            apk_path: apkPath,
            sha256,
            published_at: new Date().toISOString(),
        }, { onConflict: "application_id" });
        if (publishError) throw new Error("Release metadata update failed");

        return respond({ published: true, application_id: APP_ID, version_code: versionCode, version_name: versionName });
    } catch (error) {
        console.error("Android release publication failed", error instanceof Error ? error.message : "Unknown error");
        return respond({ error: "Pubblicazione non riuscita. Controlla configurazione e stato della release." }, 500);
    }
});
