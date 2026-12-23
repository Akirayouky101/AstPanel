import { test } from "node:test";
import assert from "node:assert/strict";
import { isRequestRecord, requestMessage, shouldNotifyResponse } from "./payload.ts";

const original = {
    id: "11111111-1111-4111-8111-111111111111",
    user_id: "22222222-2222-4222-8222-222222222222",
    stato: "pendente",
    risposta: "",
    note: "",
};

test("approval, rejection and text replies trigger notifications", () => {
    assert.ok(shouldNotifyResponse({ ...original, stato: "approvata" }, original));
    assert.ok(shouldNotifyResponse({ ...original, stato: "rifiutata" }, original));
    assert.ok(shouldNotifyResponse({ ...original, risposta: "Confermato" }, original));
    assert.ok(shouldNotifyResponse({ ...original, note: "Risposta precedente" }, original));
});

test("unchanged replies, blank edits and pending reset do not notify", () => {
    assert.equal(shouldNotifyResponse(original, original), false);
    assert.equal(shouldNotifyResponse({ ...original, risposta: "   " }, original), false);
    assert.equal(shouldNotifyResponse(original, { ...original, stato: "approvata" }), false);
    assert.equal(shouldNotifyResponse({ ...original, risposta: " A " }, { ...original, risposta: "A" }), false);
});

test("events cannot change request owner or request identity", () => {
    assert.equal(shouldNotifyResponse({ ...original, user_id: original.id, risposta: "Si" }, original), false);
    assert.equal(shouldNotifyResponse({ ...original, id: original.user_id, risposta: "Si" }, original), false);
});

test("record validation rejects malformed recipient and response", () => {
    assert.ok(isRequestRecord(original));
    assert.equal(isRequestRecord({ ...original, user_id: "invalid" }), false);
    assert.equal(isRequestRecord({ ...original, risposta: { text: "invalid" } }), false);
    assert.equal(isRequestRecord(null), false);
});

test("message carries a generic lock-screen alert without exposing request text", () => {
    assert.deepEqual(requestMessage({ ...original, risposta: "Private text" }, "device-token"), {
        token: "device-token",
        data: { type: "request_response", employee_id: original.user_id, request_id: original.id },
        android: { priority: "high", ttl: "86400s", collapse_key: original.id },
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
    });
});
