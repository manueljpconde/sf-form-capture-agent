import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { NavigationMixin } from 'lightning/navigation';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getLatestCapture from '@salesforce/apex/FormCaptureController.getLatestCapture';
import getPendingFiles from '@salesforce/apex/FormCaptureController.getPendingFiles';
import getConfirmedForms from '@salesforce/apex/FormCaptureController.getConfirmedForms';
import getProgress from '@salesforce/apex/FormCaptureController.getProgress';
import { buildConfetti, milestoneCrossed } from './celebrate';
import runProposal from '@salesforce/apex/FormCaptureController.runProposal';
import markReviewStarted from '@salesforce/apex/FormCaptureController.markReviewStarted';
import confirm from '@salesforce/apex/FormCaptureController.confirm';
import discard from '@salesforce/apex/FormCaptureController.discard';
import saveFormFile from '@salesforce/apex/FormCaptureController.saveFormFile';
import { buildPdfFromJpegs, toBase64 } from './pdfBuilder';

const REASONS = {
    illegible: 'Ilegível',
    uncertain: 'Duvidoso',
    not_found: 'Em branco na ficha',
    out_of_list: 'Fora da lista',
    not_on_form: 'Preencher à mão',
    conflict: 'Várias opções',
    invalid_value: 'Valor inválido'
};
const IMAGE_TYPES = ['JPG', 'JPEG', 'PNG', 'GIF', 'WEBP'];
// largest file sent through Apex (same limit as FormCaptureService.MAX_ATTACH_BYTES)
const MAX_UPLOAD_BYTES = 2700000;
// photos are reduced before joining: the model reads images up to about 1600 px on the long side
const ENCODINGS = [
    { maxEdge: 1600, quality: 0.75 },
    { maxEdge: 1400, quality: 0.62 },
    { maxEdge: 1200, quality: 0.5 }
];
const MAX_PAGES = 12;
/** File or Blob as bytes (FileReader works in every supported browser). */
const readBytes = (blob) => new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(new Uint8Array(reader.result));
    reader.onerror = () => reject(new Error('Não foi possível ler o ficheiro.'));
    reader.readAsArrayBuffer(blob);
});
const isPdfFile = (f) => f.type === 'application/pdf' || /\.pdf$/i.test(f.name);
const isImageFile = (f) => (f.type || '').startsWith('image/') || /\.(jpe?g|png|webp|heic|heif|gif)$/i.test(f.name);

export default class FormCaptureReview extends NavigationMixin(LightningElement) {
    @api recordId;
    @track rows = [];
    @track pendingFiles = [];
    @track pages = [];
    @track confirmed = [];
    progress;
    celebration;
    confettiPieces = [];
    confettiTimer;
    showLargeUpload = false;
    workingMessage = '';
    workingStep = 0;
    elapsed = 0;
    timer;
    capture;
    loading = true;
    working = false;
    warningAcknowledged = false;
    photoIndex = 0;
    zoomed = false;
    error;

    acceptedFormats = ['.pdf'];
    acceptString = '.jpg,.jpeg,.png,.heic,.heif,.webp,.pdf,image/*,application/pdf';

    connectedCallback() {
        this.load();
    }

    disconnectedCallback() {
        this.stopWorking();
        clearTimeout(this.confettiTimer);
    }

    // ---------- progress panel
    startWorking(message, step = 0) {
        this.working = true;
        this.workingMessage = message;
        this.workingStep = step;
        this.elapsed = 0;
        clearInterval(this.timer);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.timer = setInterval(() => { this.elapsed += 1; }, 1000);
    }
    setStep(message, step) {
        this.workingMessage = message;
        this.workingStep = step;
    }
    stopWorking() {
        clearInterval(this.timer);
        this.timer = undefined;
        this.working = false;
        this.workingMessage = '';
        this.workingStep = 0;
    }
    get showSteps() { return this.workingStep > 0; }
    get stepValue() { return String(this.workingStep); }
    get elapsedLabel() { return `${this.elapsed} s`; }

    async load() {
        this.loading = true;
        this.error = undefined;
        try {
            const [cap, files, done, progress] = await Promise.all([
                getLatestCapture({ recordId: this.recordId }),
                getPendingFiles({ recordId: this.recordId }),
                getConfirmedForms({ recordId: this.recordId }),
                getProgress({ recordId: this.recordId }).catch(() => null)
            ]);
            this.progress = progress;
            this.capture = cap;
            this.pendingFiles = files || [];
            this.confirmed = (done || []).map((c) => ({
                ...c,
                when: c.confirmedAt ? new Date(c.confirmedAt).toLocaleString('pt-PT', { dateStyle: 'short', timeStyle: 'short' }) : '',
                summary: `${c.fieldsSaved || 0} campo(s) gravado(s)`,
                files: (c.files || []).map((f) => ({ ...f, label: `Abrir ${f.title}` }))
            }));
            this.photoIndex = 0;
            this.warningAcknowledged = false;
            this.rows = cap ? this.buildRows(cap.proposal.fields) : [];
            if (cap) {
                markReviewStarted({ captureId: cap.captureId }).catch(() => {});
            }
        } catch (e) {
            this.error = this.msg(e);
        } finally {
            this.loading = false;
        }
    }

    buildRows(fields) {
        return fields.map((f) => {
            const hasCurrent = f.currentValue !== null && f.currentValue !== undefined && f.currentValue !== '';
            const flagged = f.status === 'flagged';
            const hasProposal = f.proposedValue !== null && f.proposedValue !== undefined;
            const differs = hasProposal && hasCurrent && f.differsFromCurrent;
            const type = f.fieldType;
            const options = (f.options || []).map((o) => ({ label: o, value: o }));
            return {
                key: f.fieldApiName,
                label: f.label,
                currentValue: hasCurrent ? this.display(f.currentValue, type) : '—',
                value: hasProposal ? f.proposedValue : '',
                proposedDisplay: hasProposal ? this.display(f.proposedValue, type) : '',
                raw: f.raw,
                // never overwrite an existing different value without an explicit choice
                apply: hasProposal && !flagged && f.differsFromCurrent && !differs,
                flagged,
                differs,
                verify: f.needsVerification,
                reasonLabel: flagged ? REASONS[f.reason] || f.reason : '',
                rowClass: flagged ? 'row row-flagged' : differs ? 'row row-differs' : 'row',
                manual: flagged && f.reason === 'not_on_form',
                isPicklist: type === 'PICKLIST',
                isMulti: type === 'MULTIPICKLIST',
                isBoolean: type === 'BOOLEAN',
                isDate: type === 'DATE',
                isNumber: ['DOUBLE', 'CURRENCY', 'PERCENT', 'INTEGER'].includes(type),
                isTextArea: type === 'TEXTAREA',
                isText: !['PICKLIST', 'MULTIPICKLIST', 'BOOLEAN', 'DATE', 'DOUBLE', 'CURRENCY', 'PERCENT', 'INTEGER', 'TEXTAREA'].includes(type),
                options,
                booleanOptions: [{ label: 'Sim', value: 'true' }, { label: 'Não', value: 'false' }],
                multiValue: hasProposal && f.proposedValue ? f.proposedValue.split(';') : [],
                maxLength: f.maxLength
            };
        });
    }

    display(v, type) {
        if (type === 'BOOLEAN') return v === 'true' ? 'Sim' : v === 'false' ? 'Não' : v;
        return v;
    }

    // ---------- getters
    get hasCapture() { return !!this.capture; }
    get noCapture() { return !this.loading && !this.capture; }
    get hasPending() { return this.pendingFiles.length > 0; }
    get warning() { return this.capture && this.capture.identifierWarning; }
    get unmapped() { return (this.capture && this.capture.proposal.unmapped) || []; }
    get hasUnmapped() { return this.unmapped.length > 0; }
    get photos() { return (this.capture && this.capture.photos) || []; }
    get currentPhoto() { return this.photos[this.photoIndex]; }
    get isImage() { return this.currentPhoto && IMAGE_TYPES.includes((this.currentPhoto.fileType || '').toUpperCase()); }
    get photoUrl() {
        if (!this.currentPhoto) return null;
        return this.isImage
            ? `/sfc/servlet.shepherd/version/download/${this.currentPhoto.versionId}`
            : `/sfc/servlet.shepherd/version/renditionDownload?rendition=THUMB720BY480&versionId=${this.currentPhoto.versionId}`;
    }
    get photoClass() { return this.zoomed ? 'photo photo-zoom' : 'photo'; }
    get photoLabel() { return this.photos.length ? `${this.photoIndex + 1} / ${this.photos.length}` : ''; }
    get prevDisabled() { return this.photoIndex === 0; }
    get nextDisabled() { return this.photoIndex >= this.photos.length - 1; }
    // fields the form does not cover ("Preencher à mão") are grouped at the end, collapsed by default
    showManual = false;
    get manualRows() { return this.rows.filter((r) => r.manual); }
    get visibleRows() {
        const main = this.rows.filter((r) => !r.manual);
        const manual = this.manualRows;
        if (!manual.length) return main;
        const toggle = {
            key: '__manual', isToggle: true,
            label: `Campos que a ficha não cobre (${manual.length}): preencher à mão, se for preciso`,
            icon: this.showManual ? 'utility:chevrondown' : 'utility:chevronright'
        };
        return this.showManual ? [...main, toggle, ...manual] : [...main, toggle];
    }
    toggleManual() { this.showManual = !this.showManual; }
    get needsAck() { return !!this.warning && !this.warningAcknowledged; }
    get applyCount() { return this.rows.filter((r) => r.apply).length; }
    get flaggedCount() { return this.rows.filter((r) => r.flagged).length; }
    get confirmDisabled() { return this.working || (this.warning && !this.warningAcknowledged); }
    get confirmLabel() { return `Confirmar e gravar (${this.applyCount})`; }
    get hasPages() { return this.pages.length > 0; }
    get hasConfirmed() { return this.confirmed.length > 0; }
    get hasProgress() { return !!(this.progress && this.progress.total > 0); }
    get progressPercent() { return this.hasProgress ? Math.round((100 * this.progress.done) / this.progress.total) : 0; }
    get progressLabel() {
        if (!this.hasProgress) return '';
        const label = (this.progress.objectLabel || 'registos').toLowerCase();
        return `${this.progress.done} de ${this.progress.total} ${label} com ficha gravada (${this.progressPercent}%)`;
    }
    get hasConfetti() { return this.confettiPieces.length > 0; }
    get celebrationClass() { return this.celebration && this.celebration.big ? 'fcr-celebration fcr-celebration-big slds-m-bottom_small' : 'fcr-celebration slds-m-bottom_small'; }
    dismissCelebration() { this.celebration = undefined; }

    /** Message + confetti after a confirmation that saved at least one field; bigger on milestones. */
    celebrate(saved, before) {
        const p = this.progress || { done: 0, total: 0 };
        const label = (p.objectLabel || 'registos').toLowerCase();
        const milestone = milestoneCrossed(before === null ? Math.max(0, p.done - 1) : before, p.done, p.total);
        const remaining = Math.max(0, p.total - p.done);
        let title = 'Ficha passada para o Salesforce';
        let detail = `${saved} campo(s) gravado(s). Menos uma ficha só em papel.`;
        if (milestone && milestone.kind === 'share' && milestone.value === 100) {
            title = `Arquivo completo: todas as ${label} têm ficha gravada!`;
            detail = 'Obrigado a toda a equipa.';
        } else if (milestone) {
            title = milestone.kind === 'count'
                ? `Marco atingido: ${milestone.value} ${label} com ficha gravada!`
                : `Marco atingido: ${milestone.value}% das ${label} com ficha gravada!`;
            detail = `${saved} campo(s) gravado(s) nesta ficha. Faltam ${remaining}.`;
        }
        this.celebration = { title, detail, big: !!milestone };
        const confetti = buildConfetti(!!milestone);
        this.confettiPieces = confetti.pieces;
        clearTimeout(this.confettiTimer);
        if (confetti.pieces.length) {
            // remove the pieces once the CSS animation has finished
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            this.confettiTimer = setTimeout(() => { this.confettiPieces = []; }, confetti.durationMs);
        }
    }
    get pagesTitle() { return `Páginas da ficha (${this.pages.length}): confirme a ordem`; }
    get isPdfPhoto() { return this.currentPhoto && (this.currentPhoto.fileType || '').toUpperCase() === 'PDF'; }

    // ---------- photo viewer
    prevPhoto() { if (this.photoIndex > 0) this.photoIndex--; }
    nextPhoto() { if (this.photoIndex < this.photos.length - 1) this.photoIndex++; }
    toggleZoom() { this.zoomed = !this.zoomed; }
    openPreview() {
        if (!this.currentPhoto) return;
        this[NavigationMixin.Navigate]({
            type: 'standard__namedPage',
            attributes: { pageName: 'filePreview' },
            state: { selectedRecordId: this.currentPhoto.documentId, recordIds: this.photos.map((p) => p.documentId).join(',') }
        });
    }

    openFile(event) {
        const id = event.currentTarget.dataset.id;
        this[NavigationMixin.Navigate]({
            type: 'standard__namedPage',
            attributes: { pageName: 'filePreview' },
            state: { selectedRecordId: id }
        });
    }

    // ---------- upload / run
    handleUploadFinished() {
        this.showLargeUpload = false;
        this.toast('Ficha carregada', 'Clique em "Ler ficha".', 'success');
        this.load();
    }

    /** Photos become pages of one PDF; PDFs are attached as they are. */
    async handleFilesSelected(event) {
        this.celebration = undefined;
        const files = Array.from((event.detail && event.detail.files) || event.target.files || []);
        const images = files.filter((f) => !isPdfFile(f) && isImageFile(f));
        const pdfs = files.filter(isPdfFile);
        const other = files.filter((f) => !isPdfFile(f) && !isImageFile(f));
        if (other.length) {
            this.toast('Ficheiro não suportado', other.map((f) => f.name).join(', ') + ': use fotos (JPG, PNG) ou PDF.', 'warning');
        }
        if (images.length) {
            const added = await Promise.all(images.map((f) => this.readPage(f)));
            const all = [...this.pages, ...added.filter((p) => p)];
            if (!this.pages.length) {
                // first selection: order by the time each photo was taken, then by name
                all.sort((a, b) => a.lastModified - b.lastModified || a.name.localeCompare(b.name));
            }
            this.pages = this.numberPages(all.slice(0, MAX_PAGES));
            if (all.length > MAX_PAGES) {
                this.toast('Demasiadas páginas', `Só são usadas as primeiras ${MAX_PAGES} fotos.`, 'warning');
            }
        }
        if (pdfs.length) {
            await this.attachPdfs(pdfs);
        }
    }

    readPage(file) {
        return new Promise((resolve) => {
            const reader = new FileReader();
            reader.onload = () => resolve({ key: `${file.name}-${file.lastModified}-${file.size}`, name: file.name, lastModified: file.lastModified, dataUrl: reader.result });
            reader.onerror = () => {
                this.toast('Não foi possível abrir a foto', file.name, 'error');
                resolve(null);
            };
            reader.readAsDataURL(file);
        });
    }

    numberPages(list) {
        return list.map((p, i) => ({ ...p, label: `Página ${i + 1}`, first: i === 0, last: i === list.length - 1 }));
    }
    movePage(event) {
        const i = this.pages.findIndex((p) => p.key === event.currentTarget.dataset.key);
        const j = i + Number(event.currentTarget.dataset.dir);
        if (i < 0 || j < 0 || j >= this.pages.length) return;
        const list = [...this.pages];
        [list[i], list[j]] = [list[j], list[i]];
        this.pages = this.numberPages(list);
    }
    removePage(event) {
        this.pages = this.numberPages(this.pages.filter((p) => p.key !== event.currentTarget.dataset.key));
    }
    clearPages() { this.pages = []; }

    async attachPdfs(pdfs) {
        this.startWorking('A anexar o PDF…');
        try {
            for (const f of pdfs) {
                if (f.size > MAX_UPLOAD_BYTES) {
                    this.showLargeUpload = true;
                    this.toast('PDF grande', `${f.name} tem mais de 2,7 MB: carregue-o no campo "PDF grande" que apareceu em baixo.`, 'info');
                } else {
                    this.setStep(`A anexar ${f.name}…`, 0);
                    // eslint-disable-next-line no-await-in-loop
                    const bytes = await readBytes(f);
                    // eslint-disable-next-line no-await-in-loop
                    await saveFormFile({ recordId: this.recordId, fileName: f.name, base64Data: toBase64(bytes) });
                }
            }
            await this.load();
        } catch (e) {
            this.toast('Não foi possível anexar o PDF', this.msg(e), 'error');
        } finally {
            this.stopWorking();
        }
    }

    /** Reduces each photo, joins them into one PDF, attaches it to the record and reads the form. */
    async handleBuildAndRun() {
        this.startWorking('A juntar as páginas num PDF…', 1);
        try {
            let pdf;
            for (const enc of ENCODINGS) {
                // eslint-disable-next-line no-await-in-loop
                const jpegs = await Promise.all(this.pages.map((p) => this.toJpeg(p.dataUrl, enc.maxEdge, enc.quality)));
                pdf = buildPdfFromJpegs(jpegs);
                if (pdf.length <= MAX_UPLOAD_BYTES) break;
            }
            if (pdf.length > MAX_UPLOAD_BYTES) {
                throw new Error('As fotos são demasiado grandes. Tire fotos com menos resolução ou leia a ficha em duas partes.');
            }
            const n = this.pages.length;
            const now = new Date();
            const pad = (v) => String(v).padStart(2, '0');
            const stamp = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())} ${pad(now.getHours())}h${pad(now.getMinutes())}`;
            const fileName = `Ficha ${stamp} (${n} página${n === 1 ? '' : 's'}).pdf`;
            this.setStep('A anexar o PDF da ficha…', 2);
            await saveFormFile({ recordId: this.recordId, fileName, base64Data: toBase64(pdf) });
            this.pages = [];
            this.setStep('A ler a ficha… pode demorar até um minuto.', 3);
            await runProposal({ recordId: this.recordId, documentIds: null });
            await this.load();
        } catch (e) {
            this.toast('Não foi possível ler a ficha', this.msg(e), 'error');
            await this.load();
        } finally {
            this.stopWorking();
        }
    }

    /** One photo as a reduced JPEG (white background, orientation as shown by the browser). */
    toJpeg(dataUrl, maxEdge, quality) {
        return new Promise((resolve, reject) => {
            const img = new Image();
            img.onload = () => {
                const scale = Math.min(1, maxEdge / Math.max(img.naturalWidth, img.naturalHeight));
                const width = Math.max(1, Math.round(img.naturalWidth * scale));
                const height = Math.max(1, Math.round(img.naturalHeight * scale));
                const canvas = document.createElement('canvas');
                canvas.width = width;
                canvas.height = height;
                const ctx = canvas.getContext('2d');
                ctx.fillStyle = '#ffffff';
                ctx.fillRect(0, 0, width, height);
                ctx.drawImage(img, 0, 0, width, height);
                canvas.toBlob((blob) => {
                    if (!blob) { reject(new Error('Não foi possível converter uma foto.')); return; }
                    readBytes(blob).then((bytes) => resolve({ bytes, width, height }), reject);
                }, 'image/jpeg', quality);
            };
            img.onerror = () => reject(new Error('Não foi possível abrir uma das fotos (o formato HEIC não é suportado por este navegador: use JPG).'));
            img.src = dataUrl;
        });
    }

    async handleRun() {
        this.startWorking('A ler a ficha… pode demorar até um minuto.');
        try {
            await runProposal({ recordId: this.recordId, documentIds: null });
            await this.load();
        } catch (e) {
            this.toast('Não foi possível ler a ficha', this.msg(e), 'error');
        } finally {
            this.stopWorking();
        }
    }

    handleRefresh() { this.load(); }

    // ---------- editing
    updateRow(key, patch) {
        this.rows = this.rows.map((r) => (r.key === key ? { ...r, ...patch } : r));
    }
    handleValueChange(event) {
        const key = event.target.dataset.key;
        let value = event.detail.value;
        if (Array.isArray(value)) value = value.join(';');
        if (event.target.type === 'checkbox') return;
        this.updateRow(key, { value: value === null || value === undefined ? '' : String(value), multiValue: Array.isArray(event.detail.value) ? event.detail.value : undefined, apply: true });
    }
    handleApplyChange(event) {
        this.updateRow(event.target.dataset.key, { apply: event.target.checked });
    }
    handleAck(event) { this.warningAcknowledged = event.target.checked; }

    // ---------- confirm / discard
    async handleConfirm() {
        const decisions = this.rows.map((r) => ({ fieldApiName: r.key, value: r.value, apply: r.apply }));
        this.startWorking('A gravar no registo…');
        // unknown before (progress did not load): only this form counts, so no false milestone
        const before = this.progress ? this.progress.done : null;
        try {
            const saved = await confirm({ captureId: this.capture.captureId, decisionsJson: JSON.stringify(decisions), warningAcknowledged: this.warningAcknowledged });
            await notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            await this.load();
            if (saved > 0) {
                this.celebrate(saved, before);
            } else {
                this.toast('Proposta fechada', 'Nenhum campo foi alterado: o registo já tinha estes valores.', 'info');
            }
        } catch (e) {
            this.toast('Não foi possível gravar', this.msg(e), 'error');
        } finally {
            this.stopWorking();
        }
    }

    async handleDiscard() {
        this.startWorking('A descartar a proposta…');
        try {
            await discard({ captureId: this.capture.captureId });
            this.toast('Proposta descartada', 'Nada foi gravado no registo.', 'info');
            await this.load();
        } catch (e) {
            this.toast('Erro', this.msg(e), 'error');
        } finally {
            this.stopWorking();
        }
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
    msg(e) {
        return (e && e.body && e.body.message) || (e && e.message) || 'Erro desconhecido';
    }
}
