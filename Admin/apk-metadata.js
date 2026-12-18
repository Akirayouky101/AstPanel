const MAX_APK_BYTES = 157286400;
const MAX_MANIFEST_BYTES = 4194304;

function invalid(message) {
    throw new Error(`APK non valido: ${message}`);
}

function view(bytes) {
    return new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
}

function range(bytes, offset, length) {
    if (!Number.isSafeInteger(offset) || !Number.isSafeInteger(length) ||
        offset < 0 || length < 0 || offset + length > bytes.length) invalid('dati troncati.');
    return bytes.subarray(offset, offset + length);
}

async function read(blob, offset, length) {
    if (offset < 0 || length < 0 || offset + length > blob.size) invalid('archivio troncato.');
    const bytes = new Uint8Array(await blob.slice(offset, offset + length).arrayBuffer());
    if (bytes.length !== length) invalid('lettura incompleta.');
    return bytes;
}

function crc32(bytes) {
    let crc = 0xffffffff;
    for (const byte of bytes) {
        crc ^= byte;
        for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
    }
    return (crc ^ 0xffffffff) >>> 0;
}

async function manifestFromZip(blob) {
    if (!blob || blob.size < 22 || blob.size > MAX_APK_BYTES) invalid('dimensione non consentita (massimo 150 MB).');
    const tail = await read(blob, Math.max(0, blob.size - 65557), Math.min(blob.size, 65557));
    const tailView = view(tail);
    let end = -1;
    for (let offset = tail.length - 22; offset >= 0; offset--) {
        if (tailView.getUint32(offset, true) === 0x06054b50 &&
            offset + 22 + tailView.getUint16(offset + 20, true) === tail.length) {
            end = offset;
            break;
        }
    }
    if (end < 0) invalid('directory ZIP assente.');
    const entries = tailView.getUint16(end + 10, true);
    const directorySize = tailView.getUint32(end + 12, true);
    const directoryOffset = tailView.getUint32(end + 16, true);
    const endOffset = blob.size - tail.length + end;
    if (tailView.getUint16(end + 4, true) !== 0 || tailView.getUint16(end + 6, true) !== 0 ||
        entries !== tailView.getUint16(end + 8, true) || entries === 0xffff ||
        directorySize > 16777216 || directoryOffset + directorySize !== endOffset) {
        invalid('formato ZIP non supportato.');
    }
    const directory = await read(blob, directoryOffset, directorySize);
    const directoryView = view(directory);
    let position = 0;
    let manifest;
    for (let entry = 0; entry < entries; entry++) {
        range(directory, position, 46);
        if (directoryView.getUint32(position, true) !== 0x02014b50) invalid('directory ZIP danneggiata.');
        const nameLength = directoryView.getUint16(position + 28, true);
        const extraLength = directoryView.getUint16(position + 30, true);
        const commentLength = directoryView.getUint16(position + 32, true);
        const name = new TextDecoder().decode(range(directory, position + 46, nameLength));
        range(directory, position, 46 + nameLength + extraLength + commentLength);
        if (name === 'AndroidManifest.xml') {
            if (manifest) invalid('manifest duplicato.');
            manifest = {
                flags: directoryView.getUint16(position + 8, true),
                method: directoryView.getUint16(position + 10, true),
                crc: directoryView.getUint32(position + 16, true),
                compressed: directoryView.getUint32(position + 20, true),
                size: directoryView.getUint32(position + 24, true),
                offset: directoryView.getUint32(position + 42, true)
            };
        }
        position += 46 + nameLength + extraLength + commentLength;
    }
    if (position !== directory.length || !manifest) invalid('AndroidManifest.xml assente.');
    if (manifest.flags & 1 || ![0, 8].includes(manifest.method) ||
        manifest.size < 8 || manifest.size > MAX_MANIFEST_BYTES ||
        manifest.compressed < 1 || manifest.compressed > MAX_MANIFEST_BYTES) invalid('manifest non supportato.');
    const header = view(await read(blob, manifest.offset, 30));
    if (header.getUint32(0, true) !== 0x04034b50 ||
        header.getUint16(6, true) !== manifest.flags || header.getUint16(8, true) !== manifest.method) {
        invalid('intestazione del manifest danneggiata.');
    }
    const nameLength = header.getUint16(26, true);
    const name = new TextDecoder().decode(await read(blob, manifest.offset + 30, nameLength));
    if (name !== 'AndroidManifest.xml') invalid('nome del manifest incoerente.');
    const dataOffset = manifest.offset + 30 + nameLength + header.getUint16(28, true);
    if (dataOffset + manifest.compressed > directoryOffset) invalid('posizione del manifest non valida.');
    const compressed = await read(blob, dataOffset, manifest.compressed);
    let bytes = compressed;
    if (manifest.method === 8) {
        const reader = new Blob([compressed]).stream()
            .pipeThrough(new DecompressionStream('deflate-raw')).getReader();
        const chunks = [];
        let size = 0;
        try {
            while (true) {
                const result = await reader.read();
                if (result.done) break;
                size += result.value.length;
                if (size > manifest.size) {
                    await reader.cancel();
                    invalid('manifest decompresso troppo grande.');
                }
                chunks.push(result.value);
            }
        } finally {
            reader.releaseLock();
        }
        bytes = new Uint8Array(size);
        let offset = 0;
        for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
    }
    if (bytes.length !== manifest.size || crc32(bytes) !== manifest.crc) invalid('manifest corrotto.');
    return bytes;
}

function stringPool(bytes, headerSize) {
    if (headerSize < 28) invalid('tabella stringhe danneggiata.');
    const data = view(bytes);
    const count = data.getUint32(8, true);
    const flags = data.getUint32(16, true);
    const start = data.getUint32(20, true);
    const styles = data.getUint32(24, true);
    range(bytes, headerSize, count * 4);
    if (start < headerSize + count * 4 || start >= bytes.length) invalid('tabella stringhe non valida.');
    const strings = range(bytes, start, (styles || bytes.length) - start);
    const stringsView = view(strings);
    return Array.from({ length: count }, (_, index) => {
        let offset = data.getUint32(headerSize + index * 4, true);
        function length(utf8) {
            range(strings, offset, utf8 ? 1 : 2);
            let value = utf8 ? strings[offset++] : stringsView.getUint16(offset, true);
            if (!utf8) offset += 2;
            const mask = utf8 ? 0x80 : 0x8000;
            if (value & mask) {
                range(strings, offset, utf8 ? 1 : 2);
                value = ((value & (mask - 1)) << (utf8 ? 8 : 16)) |
                    (utf8 ? strings[offset++] : stringsView.getUint16(offset, true));
                if (!utf8) offset += 2;
            }
            return value;
        }
        const utf8 = (flags & 0x100) !== 0;
        if (utf8) length(true);
        const size = length(utf8) * (utf8 ? 1 : 2);
        const value = range(strings, offset, size);
        const terminator = range(strings, offset + size, utf8 ? 1 : 2);
        if (terminator.some(byte => byte !== 0)) invalid('stringa non terminata.');
        return new TextDecoder(utf8 ? 'utf-8' : 'utf-16le', { fatal: true }).decode(value);
    });
}

export async function readApkMetadata(blob) {
    const bytes = await manifestFromZip(blob);
    const data = view(bytes);
    if (data.getUint16(0, true) !== 3 || data.getUint16(2, true) !== 8 ||
        data.getUint32(4, true) !== bytes.length) invalid('manifest Android binario non valido.');
    let strings;
    let resources = [];
    for (let offset = 8; offset < bytes.length;) {
        range(bytes, offset, 8);
        const type = data.getUint16(offset, true);
        const headerSize = data.getUint16(offset + 2, true);
        const size = data.getUint32(offset + 4, true);
        if (headerSize < 8 || size < headerSize) invalid('blocco XML danneggiato.');
        const chunk = range(bytes, offset, size);
        const values = view(chunk);
        if (type === 1) strings = stringPool(chunk, headerSize);
        if (type === 0x180) {
            if ((size - headerSize) % 4 !== 0) invalid('mappa risorse danneggiata.');
            resources = Array.from({ length: (size - headerSize) / 4 },
                (_, index) => values.getUint32(headerSize + index * 4, true));
        }
        if (type === 0x102) {
            if (!strings || headerSize !== 16) invalid('elemento XML non valido.');
            range(chunk, headerSize, 20);
            const name = strings[values.getUint32(headerSize + 4, true)];
            if (name !== 'manifest') invalid('elemento radice diverso da manifest.');
            const attributeStart = values.getUint16(headerSize + 8, true);
            const attributeSize = values.getUint16(headerSize + 10, true);
            const count = values.getUint16(headerSize + 12, true);
            if (attributeStart < 20 || attributeSize < 20) invalid('attributi non validi.');
            const metadata = {};
            for (let index = 0; index < count; index++) {
                const position = headerSize + attributeStart + index * attributeSize;
                range(chunk, position, attributeSize);
                const namespace = strings[values.getUint32(position, true)];
                const nameIndex = values.getUint32(position + 4, true);
                const attributeName = strings[nameIndex];
                const resource = resources[nameIndex];
                let field;
                if (values.getUint32(position, true) === 0xffffffff && attributeName === 'package') field = 'applicationId';
                if (namespace === 'http://schemas.android.com/apk/res/android') {
                    if (resource === 0x0101021b || attributeName === 'versionCode') field = 'versionCode';
                    if (resource === 0x0101021c || attributeName === 'versionName') field = 'versionName';
                    if (attributeName === 'versionCodeMajor' && values.getUint32(position + 16, true) !== 0) {
                        invalid('version code lungo non supportato.');
                    }
                }
                if (!field) continue;
                if (Object.hasOwn(metadata, field)) invalid('versione duplicata.');
                const valueType = chunk[position + 15];
                const value = values.getUint32(position + 16, true);
                const raw = values.getUint32(position + 8, true);
                if (valueType === 1) invalid('versione riferita a risorse: ricompila con una versione esplicita.');
                metadata[field] = field === 'versionCode' && [0x10, 0x11].includes(valueType)
                    ? value : strings[raw === 0xffffffff ? value : raw];
            }
            if (typeof metadata.applicationId !== 'string' || !metadata.applicationId ||
                !Number.isSafeInteger(metadata.versionCode) || metadata.versionCode < 1 ||
                typeof metadata.versionName !== 'string' || !/^[0-9A-Za-z._+-]{1,40}$/.test(metadata.versionName)) {
                invalid('package, version code o versione visibile mancanti/non validi.');
            }
            return metadata;
        }
        offset += size;
    }
    invalid('elemento manifest assente.');
}
