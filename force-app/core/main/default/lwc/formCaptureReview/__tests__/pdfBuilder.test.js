import { buildPdfFromJpegs, toBase64 } from '../pdfBuilder';

// smallest valid baseline JPEG (1x1 pixel)
const fromBase64 = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
const JPEG_1PX = fromBase64(
    '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=');

const text = (bytes) => Array.from(bytes, (b) => String.fromCharCode(b)).join('');

describe('pdfBuilder', () => {
    it('junta as imagens num PDF, uma página por imagem, pela ordem dada', () => {
        const pdf = buildPdfFromJpegs([
            { bytes: JPEG_1PX, width: 1200, height: 1600 },
            { bytes: JPEG_1PX, width: 1600, height: 1200 },
            { bytes: JPEG_1PX, width: 1000, height: 1000 }
        ]);
        const t = text(pdf);
        expect(t.startsWith('%PDF-1.4')).toBe(true);
        expect(t.trimEnd().endsWith('%%EOF')).toBe(true);
        expect(t).toContain('/Count 3');
        expect((t.match(/\/Type \/Page /g) || []).length).toBe(3);
        expect((t.match(/\/Filter \/DCTDecode/g) || []).length).toBe(3);
        // portrait page keeps its proportions, long side = A4 (842 pt)
        expect(t).toContain('/MediaBox [0 0 631.50 842.00]');
        expect(t).toContain('/MediaBox [0 0 842.00 631.50]');
    });

    it('a tabela xref aponta para o início de cada objeto', () => {
        const pdf = buildPdfFromJpegs([{ bytes: JPEG_1PX, width: 10, height: 20 }, { bytes: JPEG_1PX, width: 20, height: 10 }]);
        const t = text(pdf);
        const start = Number(t.match(/startxref\n(\d+)/)[1]);
        expect(t.slice(start, start + 4)).toBe('xref');
        const entries = t.slice(start).split('\n').slice(3).filter((l) => / n $/.test(l));
        entries.forEach((line, i) => {
            const offset = Number(line.slice(0, 10));
            expect(t.slice(offset, offset + `${i + 1} 0 obj`.length)).toBe(`${i + 1} 0 obj`);
        });
    });

    it('recusa uma lista vazia', () => {
        expect(() => buildPdfFromJpegs([])).toThrow();
    });

    it('converte para base64 em blocos, sem perder bytes', () => {
        const big = new Uint8Array(100000).map((_, i) => i % 256);
        expect(Array.from(fromBase64(toBase64(big)))).toEqual(Array.from(big));
    });
});
