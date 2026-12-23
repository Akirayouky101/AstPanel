import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { firebaseSender, requiredEnv, sameSecret } from "../_shared/firebase.ts";
import { effectiveResponse, isRequestRecord, requestMessage, shouldNotifyResponse } from "./payload.ts";

Deno.serve(async (req: Request) => {
    if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
    try {
        const providedSecret = req.headers.get("x-request-push-secret");
        const expectedSecret = requiredEnv("REQUEST_PUSH_WEBHOOK_SECRET");
        if (!providedSecret) {
            console.warn("Request push authentication failed: x-request-push-secret header missing or empty.");
            return new Response("Unauthorized", { status: 401 });
        }
        if (!await sameSecret(providedSecret, expectedSecret)) {
            console.warn("Request push authentication failed: webhook secret mismatch.");
            return new Response("Unauthorized", { status: 401 });
        }
        let body;
        try {
            body = await req.json();
        } catch {
            return new Response("Invalid JSON", { status: 400 });
        }
        if (body?.type !== "UPDATE" || body?.table !== "requests" || body?.schema !== "public") {
            return new Response("Unsupported event", { status: 400 });
        }
        if (!isRequestRecord(body.record) || !isRequestRecord(body.old_record)) {
            return new Response("Invalid request records; enable full replica identity", { status: 400 });
        }
        if (!shouldNotifyResponse(body.record, body.old_record)) return new Response("No response change");

        const db = createClient(requiredEnv("SUPABASE_URL"), requiredEnv("SUPABASE_SERVICE_ROLE_KEY"));
        const { data: pushSettings, error: settingsError } = await db.from("push_settings")
            .select("enabled").eq("singleton", true).single();
        if (settingsError) throw new Error("Push settings lookup failed");
        if (pushSettings.enabled) {
            // The transactional database trigger already queued this response exactly once.
            return Response.json({ queued: true, transport: "unified_firebase" });
        }
        const { data: current, error: requestError } = await db.from("requests")
            .select("id,user_id,stato,risposta,note").eq("id", body.record.id).maybeSingle();
        if (requestError) throw new Error("Request lookup failed");
        // Never deliver a stale webhook or use its payload as the source of the recipient.
        if (!isRequestRecord(current) || current.user_id !== body.record.user_id ||
            current.stato !== body.record.stato || effectiveResponse(current) !== effectiveResponse(body.record)) {
            return new Response("Request removed or superseded");
        }
        const [android, ios] = await Promise.all([
            db.from("android_push_tokens").select("token").eq("user_id", current.user_id),
            db.from("ios_push_tokens").select("token").eq("user_id", current.user_id),
        ]);
        if (android.error || ios.error) throw new Error("Device lookup failed");
        const devices = [
            ...(android.data ?? []).map(device => ({ ...device, table: "android_push_tokens" })),
            ...(ios.data ?? []).map(device => ({ ...device, table: "ios_push_tokens" })),
        ];
        if (!devices.length) return Response.json({ sent: 0, reason: "no_registered_devices" });

        const send = await firebaseSender();
        let sent = 0, failed = 0;
        for (const device of devices) {
            try {
                const result = await send(requestMessage(current, device.token));
                if (result === "unregistered") {
                    const { error } = await db.from(device.table).delete()
                        .eq("token", device.token).eq("user_id", current.user_id);
                    if (error) throw new Error("Expired device cleanup failed");
                } else {
                    sent++;
                }
            } catch {
                failed++;
                console.error("FCM delivery failed", { requestId: current.id });
            }
        }
        return Response.json({ sent, failed }, { status: failed ? 502 : 200 });
    } catch {
        // Do not log credentials, device tokens or user-provided response text.
        console.error("Request push failed; check server configuration, database access and FCM permissions.");
        return Response.json({ error: "Request push delivery failed" }, { status: 500 });
    }
});
