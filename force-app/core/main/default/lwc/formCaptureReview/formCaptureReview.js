import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { NavigationMixin } from 'lightning/navigation';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getLatestCapture from '@salesforce/apex/FormCaptureController.getLatestCapture';
import getPendingFiles from '@salesforce/apex/FormCaptureController.getPendingFiles';
import runProposal from '@salesforce/apex/FormCaptureController.runProposal';
import markReviewStarted from '@salesforce/apex/FormCaptureController.markReviewStarted';
import confirm from '@salesforce/apex/FormCaptureController.confirm';
import discard from '@salesforce/apex/FormCaptureController.discard';

const REASONS = {
    illegible: 'Ilegível',
    uncertain: 'Duvidoso',
    not_found: 'Não encontrado',
    out_of_list: 'Fora da lista',
    not_on_form: 'Preencher à mão',
    conflict: 'Várias opções',
    invalid_value: 'Valor inválido'
};
const IMAGE_TYPES = ['JPG', 'JPEG', 'PNG', 'GIF', 'WEBP'];

export default class FormCaptureReview extends NavigationMixin(LightningElement) {
    @api recordId;
    @track rows = [];
    @track pendingFiles = [];
    capture;
    loading = true;
    working = false;
    warningAcknowledged = false;
    photoIndex = 0;
    zoomed = false;
    error;

    acceptedFormats = ['.jpg', '.jpeg', '.png', '.heic', '.webp', '.pdf'];

    connectedCallback() {
        this.load();
    }

    async load() {
        this.loading = true;
        this.error = undefined;
        try {
            const [cap, files] = await Promise.all([
                getLatestCapture({ recordId: this.recordId }),
                getPendingFiles({ recordId: this.recordId })
            ]);
            this.capture = cap;
            this.pendingFiles = files || [];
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
    get applyCount() { return this.rows.filter((r) => r.apply).length; }
    get flaggedCount() { return this.rows.filter((r) => r.flagged).length; }
    get confirmDisabled() { return this.working || (this.warning && !this.warningAcknowledged); }
    get confirmLabel() { return `Confirmar e gravar (${this.applyCount})`; }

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

    // ---------- upload / run
    handleUploadFinished() {
        this.toast('Fotos carregadas', 'Peça ao agente para preencher a ficha, ou clique em "Ler ficha".', 'success');
        this.load();
    }

    async handleRun() {
        this.working = true;
        try {
            await runProposal({ recordId: this.recordId, documentIds: null });
            await this.load();
        } catch (e) {
            this.toast('Não foi possível ler a ficha', this.msg(e), 'error');
        } finally {
            this.working = false;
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
        this.working = true;
        try {
            const saved = await confirm({ captureId: this.capture.captureId, decisionsJson: JSON.stringify(decisions), warningAcknowledged: this.warningAcknowledged });
            this.toast('Registo atualizado', `${saved} campo(s) gravado(s). Ficou registado quem confirmou e quando.`, 'success');
            await notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            await this.load();
        } catch (e) {
            this.toast('Não foi possível gravar', this.msg(e), 'error');
        } finally {
            this.working = false;
        }
    }

    async handleDiscard() {
        this.working = true;
        try {
            await discard({ captureId: this.capture.captureId });
            this.toast('Proposta descartada', 'Nada foi gravado no registo.', 'info');
            await this.load();
        } catch (e) {
            this.toast('Erro', this.msg(e), 'error');
        } finally {
            this.working = false;
        }
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
    msg(e) {
        return (e && e.body && e.body.message) || (e && e.message) || 'Erro desconhecido';
    }
}
