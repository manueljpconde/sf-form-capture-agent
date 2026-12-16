import { createElement } from 'lwc';
import FormCaptureReview from 'c/formCaptureReview';
import getLatestCapture from '@salesforce/apex/FormCaptureController.getLatestCapture';
import getPendingFiles from '@salesforce/apex/FormCaptureController.getPendingFiles';

jest.mock('@salesforce/apex/FormCaptureController.getLatestCapture', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.getPendingFiles', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.runProposal', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.markReviewStarted', () => ({ default: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.confirm', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/FormCaptureController.discard', () => ({ default: jest.fn() }), { virtual: true });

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
        expect(el.shadowRoot.querySelector('lightning-file-upload')).not.toBeNull();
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
        expect(byKey.Short_Term_Memory__c).toBe(false);
        const confirmBtn = [...el.shadowRoot.querySelectorAll('lightning-button')].find((b) => (b.label || '').startsWith('Confirmar'));
        expect(confirmBtn.disabled).toBe(true);
    });
});
