import { JWT } from "npm:google-auth-library@9.15.1";

export function requiredEnv(name: string): string {
    const value = Deno.env.get(name);
    if (!value) throw new Error(`Missing server configuration: ${name}`);
    return value;
}

export async function sameSecret(actual: string, expected: string): Promise<boolean> {
    const encoder = new TextEncoder();
    const hashes = await Promise.all([actual, expected].map(value =>
        crypto.subtle.digest("SHA-256", encoder.encode(value))));
    const a = new Uint8Array(hashes[0]), b = new Uint8Array(hashes[1]);
    let difference = 0;
    for (let i = 0; i < a.length; i++) difference |= a[i] ^ b[i];
    return difference === 0;
}

export async function firebaseSender() {
    const credentials = JSON.parse(requiredEnv("FIREBASE_SERVICE_ACCOUNT"));
    if (credentials.project_id !== "zg-dipendenti" ||
        typeof credentials.client_email !== "string" || typeof credentials.private_key !== "string") {
        throw new Error("Invalid Firebase service account configuration");
    }
    const auth = new JWT({
        email: credentials.client_email,
        key: credentials.private_key,
        scopes: ["https://www.googleapis.com/auth/firebase.messaging"],
    });
    const accessToken = await auth.getAccessToken();
    if (!accessToken.token) throw new Error("Firebase authorization failed");
    return async (message: object): Promise<"sent" | "unregistered"> => {
        const response = await fetch(
            `https://fcm.googleapis.com/v1/projects/${credentials.project_id}/messages:send`, {
                method: "POST",
                headers: { Authorization: `Bearer ${accessToken.token}`, "Content-Type": "application/json" },
                body: JSON.stringify({ message }),
            });
        if (response.ok) return "sent";
        const result = await response.json();
        if (result?.error?.details?.some((detail: { errorCode?: string }) => detail.errorCode === "UNREGISTERED")) {
            return "unregistered";
        }
        throw new Error(`FCM HTTP ${response.status}`);
    };
}
