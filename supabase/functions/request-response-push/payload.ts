export type RequestRecord = {
    id: string;
    user_id: string;
    stato: string;
    risposta?: string | null;
    note?: string | null;
};

export function isRequestRecord(value: unknown): value is RequestRecord {
    if (!value || typeof value !== "object") return false;
    const row = value as Record<string, unknown>;
    const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    return typeof row.id === "string" && uuid.test(row.id) &&
        typeof row.user_id === "string" && uuid.test(row.user_id) &&
        typeof row.stato === "string" &&
        [row.risposta, row.note].every(v => v == null || typeof v === "string");
}

export function effectiveResponse(row: RequestRecord): string {
    return row.risposta?.trim() || row.note?.trim() || "";
}

export function shouldNotifyResponse(current: RequestRecord, previous: RequestRecord): boolean {
    if (current.id !== previous.id || current.user_id !== previous.user_id) return false;
    const changedAnswer = effectiveResponse(current) !== "" &&
        effectiveResponse(current) !== effectiveResponse(previous);
    const changedDecision = current.stato !== previous.stato && current.stato !== "pendente";
    return changedAnswer || changedDecision;
}

export function requestMessage(row: RequestRecord, token: string) {
    return {
        token,
        data: { type: "request_response", employee_id: row.user_id, request_id: row.id },
        android: { priority: "high", ttl: "86400s", collapse_key: row.id },
        apns: {
            headers: { "apns-priority": "10", "apns-push-type": "alert" },
            payload: { aps: {
                alert: {
                    title: "Risposta alla tua richiesta",
                    body: "L'ufficio ha aggiornato una tua richiesta. Tocca per leggerla.",
                },
                sound: "default",
            } },
        },
    };
}
