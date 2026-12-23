export type PushJob = {
    id: string;
    user_id: string;
    kind: "request_response" | "task" | "communication" | "approval" | "clock_reminder" | "admin_request" | "admin_internal";
    entity_id: string;
    payload: { stage?: string; day?: string; revision?: number; reason?: string;
        notification_title?: string; notification_body?: string };
    expires_at: string;
    lease_id: string;
    sent_tokens: string[];
    attempts: number;
};

export function firebaseMessage(job: PushJob, token: string, now = Date.now()) {
    const ttl = Math.max(0, Math.min(86400, Math.floor((Date.parse(job.expires_at) - now) / 1000)));
    const data: Record<string, string> = {
        type: job.kind, employee_id: job.user_id, entity_id: job.entity_id, event_id: job.id,
        expires_at: job.expires_at,
    };
    if (job.kind === "request_response") data.request_id = job.entity_id;
    if (job.payload.reason === "deadline" || job.payload.reason === "internal_thread") data.reason = job.payload.reason;
    if (job.kind === "communication" && job.payload.reason === "internal_thread") {
        if (job.payload.notification_title) data.notification_title = job.payload.notification_title;
        if (job.payload.notification_body) data.notification_body = job.payload.notification_body;
    }
    if (job.kind === "clock_reminder") {
        data.stage = job.payload.stage ?? "";
        data.day = job.payload.day ?? "";
    }
    const titles: Record<PushJob["kind"], [string, string]> = {
        request_response: ["Risposta alla tua richiesta", "L'ufficio ha aggiornato una tua richiesta. Tocca per leggerla."],
        task: ["Aggiornamento lavorazioni", "Controlla le lavorazioni assegnate."],
        communication: ["Nuova comunicazione", "Hai una nuova comunicazione da leggere."],
        approval: ["Aggiornamento preventivo", "Apri il pannello web per consultare il preventivo."],
        clock_reminder: ["Promemoria timbratura", "Ricordati di aggiornare la timbratura."],
        admin_request: ["Nuova richiesta", "Un dipendente ha inviato una richiesta. Apri l'app per consultarla."],
        admin_internal: ["Comunicazione interna", "Hai un nuovo messaggio. Apri l'app per leggerlo."],
    };
    const clockStages: Record<string, [string, string]> = {
        entry: ["Timbra ingresso", "Non risulta ancora la timbratura di ingresso di oggi."],
        break_start: ["Pausa pranzo", "È il momento di registrare l'inizio della pausa."],
        break_end: ["Fine pausa", "Registra la fine della pausa per riprendere il turno."],
        end_day: ["Timbra uscita", "Ricordati di registrare la fine della giornata lavorativa."],
    };
    let [title, body] = titles[job.kind];
    if (job.kind === "communication" && job.payload.reason === "internal_thread") {
        title = job.payload.notification_title || "Comunicazione interna";
        body = job.payload.notification_body || "Hai un nuovo messaggio nelle Comunicazioni Interne.";
    } else if (job.kind === "clock_reminder" && job.payload.stage && clockStages[job.payload.stage]) {
        [title, body] = clockStages[job.payload.stage];
    }
    return {
        token, data,
        android: { priority: "high", ttl: `${ttl}s`, collapse_key: `${job.kind}:${job.entity_id}` },
        webpush: { headers: { TTL: String(ttl), Urgency: "high" } },
        apns: {
            headers: {
                "apns-priority": "10",
                "apns-push-type": "alert",
                "apns-expiration": String(Math.floor(Date.parse(job.expires_at) / 1000)),
            },
            payload: { aps: {
                alert: { title, body },
                sound: "default",
                ...(job.kind === "clock_reminder" ? { category: "CLOCK_REMINDER" } : {}),
            } },
        },
    };
}
