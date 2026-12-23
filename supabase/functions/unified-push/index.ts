import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { firebaseSender, requiredEnv, sameSecret } from "../_shared/firebase.ts";
import { firebaseMessage, type PushJob } from "./message.ts";

Deno.serve(async (req: Request) => {
    if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
    try {
        const secret = req.headers.get("x-request-push-secret");
        if (!secret || !await sameSecret(secret, requiredEnv("REQUEST_PUSH_WEBHOOK_SECRET"))) {
            console.warn("Unified push: invalid or missing webhook authentication.");
            return new Response("Unauthorized", { status: 401 });
        }
        const db = createClient(requiredEnv("SUPABASE_URL"), requiredEnv("SUPABASE_SERVICE_ROLE_KEY"));
        const { data, error } = await db.rpc("claim_push_jobs");
        if (error) throw new Error("Push queue claim failed");
        const jobs: PushJob[] = data ?? [];
        if (!jobs.length) return Response.json({ processed: 0 });
        const send = await firebaseSender();
        let failed = 0;
        for (const job of jobs) {
            try {
                const tables = job.kind === "admin_request" || job.kind === "admin_internal"
                    ? ["admin_android_push_tokens"]
                    : ["android_push_tokens", "ios_push_tokens", "web_push_tokens"];
                const results = await Promise.all(tables.map(table =>
                    db.from(table).select("token").eq("user_id", job.user_id)));
                if (results.some(result => result.error)) throw new Error("Push device lookup failed");
                const devices = results.flatMap((result, index) =>
                    (result.data ?? []).map(device => ({ ...device, table: tables[index] })));
                const sent = new Set(job.sent_tokens);
                let deviceFailures = 0;
                for (const device of devices) {
                    if (sent.has(device.token)) continue;
                    // Recheck ownership, cancellations and expiry immediately before each delivery.
                    const current = await db.from("push_outbox").select("*").eq("id", job.id)
                        .eq("lease_id", job.lease_id).eq("status", "sending").maybeSingle();
                    if (current.error) throw new Error("Push lease lookup failed");
                    if (!current.data) break;
                    const valid = await db.rpc("push_job_valid", { job: current.data });
                    if (valid.error) throw new Error("Push recipient validation failed");
                    if (!valid.data) {
                        const cancelled = await db.from("push_outbox").update({ status: "cancelled" })
                            .eq("id", job.id).eq("lease_id", job.lease_id).eq("status", "sending");
                        if (cancelled.error) throw new Error("Push cancellation failed");
                        break;
                    }
                    const owner = await db.from(device.table).select("token").eq("token", device.token)
                        .eq("user_id", job.user_id).maybeSingle();
                    if (owner.error) throw new Error("Push ownership lookup failed");
                    if (!owner.data) continue;
                    let result: "sent" | "unregistered";
                    try {
                        result = await send(firebaseMessage(job, device.token));
                    } catch {
                        deviceFailures++;
                        console.error("FCM device delivery failed; remaining devices will still be attempted", { id: job.id });
                        continue;
                    }
                    if (result === "unregistered") {
                        const removed = await db.from(device.table).delete().eq("token", device.token).eq("user_id", job.user_id);
                        if (removed.error) throw new Error("Expired push token cleanup failed");
                    }
                    sent.add(device.token);
                    const checkpoint = await db.from("push_outbox").update({ sent_tokens: [...sent] })
                        .eq("id", job.id).eq("lease_id", job.lease_id).eq("status", "sending");
                    if (checkpoint.error) throw new Error("Push delivery checkpoint failed");
                }
                if (deviceFailures) throw new Error(`FCM delivery failed on ${deviceFailures} device(s)`);
                const completed = await db.from("push_outbox").update({ status: "sent" })
                    .eq("id", job.id).eq("lease_id", job.lease_id).eq("status", "sending");
                if (completed.error) throw new Error("Push completion failed");
            } catch (failure) {
                failed++;
                console.error("Push job failed", { id: job.id, attempt: job.attempts,
                    error: failure instanceof Error ? failure.message : "Unknown failure" });
                const retry = await db.from("push_outbox").update({
                    status: job.attempts >= 8 ? "failed" : "pending",
                    retry_at: new Date(Date.now() + Math.min(3600, 30 * 2 ** job.attempts) * 1000).toISOString(),
                }).eq("id", job.id).eq("lease_id", job.lease_id).eq("status", "sending");
                if (retry.error) console.error("Push retry persistence failed", { id: job.id });
            }
        }
        return Response.json({ processed: jobs.length, failed }, { status: failed ? 502 : 200 });
    } catch {
        console.error("Unified push failed: check database, Firebase and webhook configuration.");
        return Response.json({ error: "Push dispatch failed" }, { status: 500 });
    }
});
