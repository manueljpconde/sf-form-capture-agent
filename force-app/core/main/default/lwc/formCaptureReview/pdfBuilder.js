/**
 * Builds a PDF (one page per image) from JPEG images, entirely in the browser.
 * No external library: each page holds one JPEG (DCTDecode) scaled to the page.
 *
 * @param {Array<{bytes: Uint8Array, width: number, height: number}>} pages JPEG images, in page order
 * @returns {Uint8Array} the PDF file
 */
const LONG_SIDE_PT = 842; // A4 long side, in points

export function buildPdfFromJpegs(pages) {
    if (!pages || !pages.length) {
        throw new Error('Sem páginas para juntar.');
    }
    const enc = (s) => {
        const out = new Uint8Array(s.length);
        for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i) & 0xff;
        return out;
    };
    const parts = [];
    const offsets = [];
    let length = 0;
    const push = (chunk) => {
        const bytes = typeof chunk === 'string' ? enc(chunk) : chunk;
        parts.push(bytes);
        length += bytes.length;
    };
    const startObject = (num) => {
        offsets[num] = length;
        push(`${num} 0 obj\n`);
    };

    // object numbers: 1 catalog, 2 pages, then 3 per page (page, image, contents)
    const pageNums = pages.map((p, i) => 3 + i * 3);
    push('%PDF-1.4\n%\xe2\xe3\xcf\xd3\n');

    startObject(1);
    push('<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
    startObject(2);
    push(`<< /Type /Pages /Kids [${pageNums.map((n) => `${n} 0 R`).join(' ')}] /Count ${pages.length} >>\nendobj\n`);

    pages.forEach((img, i) => {
        const pageNum = pageNums[i];
        const imgNum = pageNum + 1;
        const contentNum = pageNum + 2;
        const scale = LONG_SIDE_PT / Math.max(img.width, img.height);
        const w = (img.width * scale).toFixed(2);
        const h = (img.height * scale).toFixed(2);
        const content = `q ${w} 0 0 ${h} 0 0 cm /Im0 Do Q`;

        startObject(pageNum);
        push(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${w} ${h}] /Resources << /XObject << /Im0 ${imgNum} 0 R >> >> /Contents ${contentNum} 0 R >>\nendobj\n`);
        startObject(imgNum);
        push(`<< /Type /XObject /Subtype /Image /Width ${img.width} /Height ${img.height} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${img.bytes.length} >>\nstream\n`);
        push(img.bytes);
        push('\nendstream\nendobj\n');
        startObject(contentNum);
        push(`<< /Length ${content.length} >>\nstream\n${content}\nendstream\nendobj\n`);
    });

    const count = 3 + pages.length * 3;
    const xrefStart = length;
    let xref = `xref\n0 ${count}\n0000000000 65535 f \n`;
    for (let n = 1; n < count; n++) {
        xref += `${String(offsets[n]).padStart(10, '0')} 00000 n \n`;
    }
    push(xref);
    push(`trailer\n<< /Size ${count} /Root 1 0 R >>\nstartxref\n${xrefStart}\n%%EOF\n`);

    const pdf = new Uint8Array(length);
    let pos = 0;
    parts.forEach((p) => {
        pdf.set(p, pos);
        pos += p.length;
    });
    return pdf;
}

/** Base64 of a byte array, in chunks (large files would overflow String.fromCharCode). */
export function toBase64(bytes) {
    let binary = '';
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
        binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
    }
    return btoa(binary);
}
