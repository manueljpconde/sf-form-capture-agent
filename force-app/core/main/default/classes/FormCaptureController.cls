/**
 * Backend of the "Revisão de Ficha" LWC.
 */
public with sharing class FormCaptureController {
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
            Form_Capture__c c = [SELECT Id, Review_Started_At__c FROM Form_Capture__c WHERE Id = :captureId WITH USER_MODE];
            if (c.Review_Started_At__c == null) {
                c.Review_Started_At__c = System.now();
                update as user c;
            }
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
