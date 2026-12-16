import { createElement } from 'lwc';
import FormCaptureReview from 'c/formCaptureReview';
import getLatestCapture from '@salesforce/apex/FormCaptureController.getLatestCapture';
import getPendingFiles from '@salesforce/apex/FormCaptureController.getPendingFiles';
import saveFormFile from '@salesforce/apex/FormCaptureController.saveFormFile';
import runProposal from '@salesforce/apex/FormCaptureController.runProposal';
import getProgress from '@salesforce/apex/FormCaptureController.getProgress';
import confirm from '@salesforce/apex/FormCaptureController.confirm';
import getConfirmedForms from '@salesforce/apex/FormCaptureController.getConfirmedForms';

jest.mock('@salesforce/apex/FormCaptureController.getLatestCapture', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.getPendingFiles', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.getConfirmedForms', () => ({ default: jest.fn(() => Promise.resolve([])) }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.getProgress', () => ({ default: jest.fn(() => Promise.resolve({ done: 0, total: 0 })) }), { virtual: true });
jest.mock('lightning/uiRecordApi', () => ({ notifyRecordUpdateAvailable: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.runProposal', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.markReviewStarted', () => ({ default: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.confirm', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.discard', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.saveFormFile', () => ({ default: jest.fn(() => Promise.resolve('069000000000009')) }), { virtual: true });

// waits for pending promises and re-render (Jest only; the rule targets component code)
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((r) => setTimeout(r, 0));

const CAPTURE = {
    captureId: 'a0m000000000001',
    status: 'Proposed',
    identifierWarning: 'Número do Processo na ficha: "1128" ≠ registo: "1021"',
    photos: [{ versionId: '068000000000001', documentId: '069000000000001', title: 'ficha', fileType: 'PNG' }],
    proposal: {
        unmapped: [],
        fields: [
            { fieldApiName: 'Depression__c', label: 'Depressão', fieldType: 'PICKLIST', currentValue: 'Sim', proposedValue: 'Não', status: 'ok', differsFromCurrent: true, options: ['Sim', 'Não'] },
            { fieldApiName: 'Aggressive__c', label: 'Agressivo', fieldType: 'PICKLIST', currentValue: null, proposedValue: 'Com alterações', status: 'ok', differsFromCurrent: true, options: ['Com alterações', 'Sem alterações'] },
            { fieldApiName: 'Short_Term_Memory__c', label: 'Memória', fieldType: 'PICKLIST', currentValue: null, proposedValue: null, status: 'flagged', reason: 'not_on_form', options: [] }
        ]
    }
};

describe('c-form-capture-review', () => {
    afterEach(() => {
        while (document.body.firstChild) document.body.removeChild(document.body.firstChild);
        jest.clearAllMocks();
    });

    it('mostra o carregamento de fotos quando não há proposta', async () => {
        getLatestCapture.mockResolvedValue(null);
        getPendingFiles.mockResolvedValue([]);
        const el = createElement('c-form-capture-review', { is: FormCaptureReview });
        el.recordId = 'a0c000000000001';
        document.body.appendChild(el);
        await flush(); await flush();
        const input = [...el.shadowRoot.querySelectorAll('lightning-input')].find((i) => i.type === 'file');
        expect(input).not.toBeNull();
        expect(input.accept).toContain('image/*');
        expect(input.accept).toContain('.pdf');
    });

    it('fotos viram páginas por ordem de captura; PDFs são anexados tal como estão', async () => {
        getLatestCapture.mockResolvedValue(null);
        getPendingFiles.mockResolvedValue([]);
        const el = createElement('c-form-capture-review', { is: FormCaptureReview });
        el.recordId = 'a0c000000000001';
        document.body.appendChild(el);
        await flush(); await flush();
        const p2 = new File(['b'], 'IMG_0002.jpg', { type: 'image/jpeg', lastModified: 2000 });
        const p1 = new File(['a'], 'IMG_0001.jpg', { type: 'image/jpeg', lastModified: 1000 });
        const pdf = new File(['%PDF-1.4'], 'ficha.pdf', { type: 'application/pdf' });
        const input = [...el.shadowRoot.querySelectorAll('lightning-input')].find((i) => i.type === 'file');
        input.dispatchEvent(new CustomEvent('change', { detail: { files: [p2, pdf, p1] } }));
        // eslint-disable-next-line no-await-in-loop
        for (let i = 0; i < 6; i++) await flush();
        const labels = [...el.shadowRoot.querySelectorAll('.fcr-page .slds-truncate')].map((n) => n.textContent);
        expect(labels).toEqual(['IMG_0001.jpg', 'IMG_0002.jpg']);
        expect(saveFormFile).toHaveBeenCalledTimes(1);
        expect(saveFormFile.mock.calls[0][0].fileName).toBe('ficha.pdf');
        expect(saveFormFile.mock.calls[0][0].base64Data.startsWith('JVBERi0')).toBe(true);
        const build = [...el.shadowRoot.querySelectorAll('lightning-button')].find((b) => b.label === 'Juntar páginas e ler ficha');
        expect(build).toBeTruthy();
    });

    it('mostra um painel de progresso bem visível enquanto lê a ficha', async () => {
        getLatestCapture.mockResolvedValue(null);
        getPendingFiles.mockResolvedValue([{ versionId: '068000000000001', documentId: '069000000000001', title: 'ficha', fileType: 'PDF' }]);
        runProposal.mockReturnValue(new Promise(() => {})); // still reading
        const el = createElement('c-form-capture-review', { is: FormCaptureReview });
        el.recordId = 'a0c000000000001';
        document.body.appendChild(el);
        await flush(); await flush();
        const read = [...el.shadowRoot.querySelectorAll('lightning-button')].find((b) => b.label === 'Ler ficha');
        read.click();
        await flush();
        const busy = el.shadowRoot.querySelector('.fcr-busy');
        expect(busy).not.toBeNull();
        expect(busy.getAttribute('role')).toBe('status');
        expect(el.shadowRoot.querySelector('.fcr-busy-title').textContent).toContain('A ler a ficha');
        expect(el.shadowRoot.querySelector('lightning-spinner')).not.toBeNull();
    });

    it('ao gravar celebra e, ao atingir um marco, celebra em grande', async () => {
        getLatestCapture.mockResolvedValueOnce(CAPTURE).mockResolvedValue(null);
        getPendingFiles.mockResolvedValue([]);
        getProgress.mockResolvedValueOnce({ done: 9, total: 100, objectLabel: 'Avaliações Diagnósticas' })
            .mockResolvedValue({ done: 10, total: 100, objectLabel: 'Avaliações Diagnósticas' });
        confirm.mockResolvedValue(5);
        const el = createElement('c-form-capture-review', { is: FormCaptureReview });
        el.recordId = 'a0c000000000001';
        document.body.appendChild(el);
        await flush(); await flush();
        const ack = [...el.shadowRoot.querySelectorAll('lightning-input')].find((i) => i.label === 'Confirmo que esta ficha pertence a este registo');
        ack.checked = true;
        ack.dispatchEvent(new CustomEvent('change'));
        await flush();
        const btn = [...el.shadowRoot.querySelectorAll('lightning-button')].find((b) => (b.label || '').startsWith('Confirmar'));
        btn.click();
        // eslint-disable-next-line no-await-in-loop
        for (let i = 0; i < 6; i++) await flush();
        const banner = el.shadowRoot.querySelector('.fcr-celebration');
        expect(banner).not.toBeNull();
        expect(banner.classList.contains('fcr-celebration-big')).toBe(true);
        expect(el.shadowRoot.querySelector('.fcr-celebration-title').textContent).toContain('Marco atingido: 10 avaliações diagnósticas');
        expect(el.shadowRoot.querySelector('.fcr-progress').textContent).toContain('10 de 100');
        expect(el.shadowRoot.querySelectorAll('.fcr-piece').length).toBe(140);
    });

    it('depois de gravar mostra a ficha gravada e o link para a abrir', async () => {
        getLatestCapture.mockResolvedValue(null);
        getPendingFiles.mockResolvedValue([]);
        getConfirmedForms.mockResolvedValueOnce([{ captureId: 'a0m000000000002', confirmedAt: '2026-12-16T14:16:18.000Z', fieldsSaved: 12, files: [{ documentId: '069000000000001', title: 'Ficha 2026-12-16 (7 páginas)' }] }]);
        const el = createElement('c-form-capture-review', { is: FormCaptureReview });
        el.recordId = 'a0c000000000001';
        document.body.appendChild(el);
        await flush(); await flush();
        const row = el.shadowRoot.querySelector('.fcr-confirmed-row');
        expect(row).not.toBeNull();
        expect(row.textContent).toContain('12 campo(s) gravado(s)');
        const open = [...el.shadowRoot.querySelectorAll('lightning-button')].find((b) => b.label === 'Abrir Ficha 2026-12-16 (7 páginas)');
        expect(open).toBeTruthy();
    });

    it('não aplica por omissão valores que substituem dados existentes nem campos assinalados', async () => {
        getLatestCapture.mockResolvedValue(CAPTURE);
        getPendingFiles.mockResolvedValue([]);
        const el = createElement('c-form-capture-review', { is: FormCaptureReview });
        el.recordId = 'a0c000000000001';
        document.body.appendChild(el);
        await flush(); await flush();
        const applies = [...el.shadowRoot.querySelectorAll('lightning-input[data-key]')].filter((i) => i.type === 'checkbox');
        const byKey = Object.fromEntries(applies.map((i) => [i.dataset.key, i.checked]));
        expect(byKey.Depression__c).toBe(false);
        expect(byKey.Aggressive__c).toBe(true);
        const confirmBtn = [...el.shadowRoot.querySelectorAll('lightning-button')].find((b) => (b.label || '').startsWith('Confirmar'));
        expect(confirmBtn.disabled).toBe(true);
        // the reason is shown next to the disabled button
        expect(el.shadowRoot.querySelector('.fcr-ack-hint').textContent).toContain('confirme primeiro que esta ficha pertence a este registo');
        // fields the form does not cover are collapsed at the end
        expect(byKey.Short_Term_Memory__c).toBeUndefined();
        const toggle = [...el.shadowRoot.querySelectorAll('lightning-button')].find((b) => (b.label || '').startsWith('Campos que a ficha não cobre (1)'));
        expect(toggle).toBeTruthy();
        toggle.click();
        await flush();
        const keysAfter = [...el.shadowRoot.querySelectorAll('lightning-input[data-key]')].map((i) => i.dataset.key);
        expect(keysAfter).toContain('Short_Term_Memory__c');
    });
});
