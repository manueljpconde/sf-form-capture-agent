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
