// Test runner companion. Use in a private Web Crypto context, once per run.
// The observer never clicks, persists a value or returns the verification label.
async function createDisplayObserver() {
    const api = globalThis.crypto.subtle;
    const curve = { name: "ECDH", namedCurve: "P-256" };
    const pair = await api.generateKey(curve, false, ["deriveBits"]);
    const raw = await api.exportKey("raw", pair.publicKey);
    let next = 1;
    return {
        publicKey: btoa(String.fromCharCode(...new Uint8Array(raw))),
        async compare(attempt, packet, macLabel) {
            if (attempt !== next || attempt > 3 || !/^\d{6}$/.test(macLabel)) throw Error("Invalid observation");
            const bytes = Uint8Array.from(atob(packet), c => c.charCodeAt(0));
            if (bytes.length !== 99) throw Error("Truncated observation");
            const pub = await api.importKey("raw", bytes.slice(0, 65), curve, false, []);
            const bits = await api.deriveBits({ name: "ECDH", public: pub }, pair.privateKey, 256);
            const material = await api.importKey("raw", bits, "HKDF", false, ["deriveKey"]);
            const info = new TextEncoder().encode("display-" + attempt);
            const key = await api.deriveKey({ name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info },
                material, { name: "AES-GCM", length: 256 }, false, ["decrypt"]);
            const data = await api.decrypt({ name: "AES-GCM", iv: bytes.slice(65, 77) }, key, bytes.slice(77));
            const matches = new TextDecoder().decode(data) === macLabel;
            new Uint8Array(data).fill(0);
            next = matches ? next + 1 : 4;
            return matches;
        }
    };
}
