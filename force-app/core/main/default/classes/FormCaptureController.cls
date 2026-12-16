/**
 * Backend of the "Revisão de Ficha" LWC.
 */
public with sharing class FormCaptureController {
    /** Every PDF starts with "%PDF-", which is "JVBERi0" in base64. */
    @TestVisible private static final String PDF_BASE64_PREFIX = 'JVBERi0';

    public class CaptureView {
        @AuraEnabled public Id captureId;
        @AuraEnabled public String status;
        @AuraEnabled public String identifierWarning;
        @AuraEnabled public Datetime createdDate;
        @AuraEnabled public FormProposalBuilder.Proposal proposal;
        @AuraEnabled public List<Map<String, String>> photos = new List<Map<String, String>>();
    }

    @AuraEnabled
    public static CaptureView getLatestCapture(Id recordId) {
        try {
            if (!FormCaptureService.canUse()) { return null; }
            List<Form_Capture__c> caps = [SELECT Id, Status__c, Identifier_Warning__c, Proposal_JSON__c, Photo_Document_Ids__c, CreatedDate
                                          FROM Form_Capture__c
                                          WHERE Target_Record_Id__c = :recordId AND Status__c = 'Proposed' AND OwnerId = :UserInfo.getUserId()
                                          WITH USER_MODE ORDER BY CreatedDate DESC LIMIT 1];
            if (caps.isEmpty()) { return null; }
            Form_Capture__c c = caps[0];
            CaptureView v = new CaptureView();
            v.captureId = c.Id;
            v.status = c.Status__c;
            v.identifierWarning = c.Identifier_Warning__c;
            v.createdDate = c.CreatedDate;
            v.proposal = (FormProposalBuilder.Proposal) JSON.deserialize(c.Proposal_JSON__c, FormProposalBuilder.Proposal.class);
            if (String.isNotBlank(c.Photo_Document_Ids__c)) {
                List<String> ids = c.Photo_Document_Ids__c.split(',');
                for (ContentVersion cv : [SELECT Id, ContentDocumentId, Title, FileType FROM ContentVersion
                                          WHERE ContentDocumentId IN :ids AND IsLatest = TRUE WITH USER_MODE]) {
                    v.photos.add(new Map<String, String>{ 'versionId' => cv.Id, 'documentId' => cv.ContentDocumentId, 'title' => cv.Title, 'fileType' => cv.FileType });
                }
            }
            return v;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    public class ConfirmedView {
        @AuraEnabled public Id captureId;
        @AuraEnabled public Datetime confirmedAt;
        @AuraEnabled public Decimal fieldsSaved;
        @AuraEnabled public List<Map<String, String>> files = new List<Map<String, String>>();
    }

    /** The user's latest confirmed readings of this record, with the form files, so the form can be reopened. */
    @AuraEnabled
    public static List<ConfirmedView> getConfirmedForms(Id recordId) {
        try {
            List<ConfirmedView> out = new List<ConfirmedView>();
            if (!FormCaptureService.canUse()) { return out; }
            Set<String> docIds = new Set<String>();
            List<Form_Capture__c> caps = [SELECT Id, Confirmed_At__c, Fields_Saved__c, Photo_Document_Ids__c FROM Form_Capture__c
                                          WHERE Target_Record_Id__c = :recordId AND Status__c = 'Confirmed'
                                          WITH USER_MODE ORDER BY Confirmed_At__c DESC LIMIT 3];
            for (Form_Capture__c c : caps) {
                if (String.isNotBlank(c.Photo_Document_Ids__c)) { docIds.addAll(c.Photo_Document_Ids__c.split(',')); }
            }
            Map<String, ContentVersion> byDoc = new Map<String, ContentVersion>();
            for (ContentVersion cv : [SELECT ContentDocumentId, Title FROM ContentVersion
                                      WHERE ContentDocumentId IN :docIds AND IsLatest = TRUE WITH USER_MODE]) {
                byDoc.put(String.valueOf(cv.ContentDocumentId), cv);
            }
            for (Form_Capture__c c : caps) {
                ConfirmedView v = new ConfirmedView();
                v.captureId = c.Id;
                v.confirmedAt = c.Confirmed_At__c;
                v.fieldsSaved = c.Fields_Saved__c;
                for (String d : String.isBlank(c.Photo_Document_Ids__c) ? new List<String>() : c.Photo_Document_Ids__c.split(',')) {
                    ContentVersion cv = byDoc.get(d);
                    if (cv != null) { v.files.add(new Map<String, String>{ 'documentId' => d, 'title' => cv.Title }); }
                }
                out.add(v);
            }
            return out;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    public class ProgressView {
        @AuraEnabled public Integer done = 0;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public String objectLabel;
    }

    /**
     * Team progress for this object: how many records the user can see already have a confirmed form, out of
     * the records the user can see. The confirmed readings of all users are read in system mode only to get
     * the record ids (each proposal is private to its author); the count itself runs in user mode, so deleted
     * records and records the user cannot see are not counted. Only numbers are returned.
     */
    @AuraEnabled
    public static ProgressView getProgress(Id recordId) {
        try {
            ProgressView v = new ProgressView();
            if (!FormCaptureService.canUse() || recordId == null) { return v; }
            Schema.DescribeSObjectResult d = recordId.getSObjectType().getDescribe();
            String objectName = d.getName();
            v.objectLabel = d.getLabelPlural();
            v.total = Database.countQuery('SELECT COUNT() FROM ' + objectName, AccessLevel.USER_MODE);
            Set<Id> withForm = new Set<Id>();
            for (Form_Capture__c c : [SELECT Target_Record_Id__c FROM Form_Capture__c
                                      WHERE Status__c = 'Confirmed' AND Target_Object__c = :objectName WITH SYSTEM_MODE LIMIT 45000]) {
                if (c.Target_Record_Id__c instanceof Id) { withForm.add((Id) c.Target_Record_Id__c); }
            }
            v.done = withForm.isEmpty() ? 0
                : Database.countQuery('SELECT COUNT() FROM ' + objectName + ' WHERE Id IN :withForm', AccessLevel.USER_MODE);
            return v;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    @AuraEnabled
    public static List<Map<String, String>> getPendingFiles(Id recordId) {
        try {
            if (!FormCaptureService.canUse()) { return new List<Map<String, String>>(); }
            List<Id> ids = FormCaptureService.findUnprocessedFiles(recordId);
            List<Map<String, String>> out = new List<Map<String, String>>();
            for (ContentVersion cv : [SELECT Id, ContentDocumentId, Title, FileType FROM ContentVersion
                                      WHERE ContentDocumentId IN :ids AND IsLatest = TRUE WITH USER_MODE]) {
                out.add(new Map<String, String>{ 'versionId' => cv.Id, 'documentId' => cv.ContentDocumentId, 'title' => cv.Title, 'fileType' => cv.FileType });
            }
            return out;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    /** Saves a PDF built in the browser (form photos joined into one PDF) and links it to the record. */
    @AuraEnabled
    public static Id saveFormFile(Id recordId, String fileName, String base64Data) {
        try {
            if (String.isBlank(base64Data)) { throw new FormCaptureService.FormCaptureException('O ficheiro está vazio.'); }
            if (!base64Data.startsWith(PDF_BASE64_PREFIX)) {
                throw new FormCaptureService.FormCaptureException('Só é possível anexar ficheiros PDF por esta via.');
            }
            if (base64Data.length() / 4 * 3 > FormCaptureService.MAX_ATTACH_BYTES) {
                throw new FormCaptureService.FormCaptureException('O ficheiro é demasiado grande para este envio (máximo 2,7 MB).');
            }
            return FormCaptureService.attachFormFile(recordId, fileName, EncodingUtil.base64Decode(base64Data));
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    @AuraEnabled
    public static Id runProposal(Id recordId, List<Id> documentIds) {
        try {
            return FormCaptureService.propose(recordId, documentIds).captureId;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    @AuraEnabled
    public static void markReviewStarted(Id captureId) {
        try {
            FormCaptureService.markReviewStarted(captureId);
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    @AuraEnabled
    public static Integer confirm(Id captureId, String decisionsJson, Boolean warningAcknowledged) {
        try {
            List<FormCaptureService.Decision> decisions =
                (List<FormCaptureService.Decision>) JSON.deserialize(decisionsJson, List<FormCaptureService.Decision>.class);
            return FormCaptureService.confirm(captureId, decisions, warningAcknowledged);
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    @AuraEnabled
    public static void discard(Id captureId) {
        try {
            FormCaptureService.discard(captureId);
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }
}
