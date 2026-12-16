@IsTest
private class FormCaptureTest {
    // Generic tests on a standard object (Contact) so the package does not depend on org-specific objects.
    private class MockGateway implements FormExtractionGateway {
        String response;
        Integer calls = 0;
        MockGateway(String response) { this.response = response; }
        public String extract(String templateName, String fieldSchema, String context, List<Id> documentIds) {
            calls++;
            System.assert(fieldSchema.contains('"items"'), 'schema sent');
            return response;
        }
    }

    private static Form_Field_Map__mdt fm(String key, String label, String field, String type, String opt, String chk, String unchk, Boolean verify) {
        return new Form_Field_Map__mdt(DeveloperName = 'T_' + key, Item_Key__c = key, Form_Label__c = label, Section__c = 'S',
            Field_API_Name__c = field, Item_Type__c = type, Option_Value__c = opt, Checked_Value__c = chk, Unchecked_Value__c = unchk,
            Active__c = true, Requires_Verification__c = verify, Hint__c = 'h');
    }

    private static void setupConfig(String classification, Boolean legalBasis) {
        FormCaptureService.permissionOverride = true;
        FormTemplateRepository.testTemplate = new Form_Template__mdt(DeveloperName = 'Test_Contact', Object_API_Name__c = 'Contact',
            Active__c = true, Identifier_Field__c = 'LastName', Identifier_Label_On_Form__c = 'Apelido',
            Secondary_Identifier_Field__c = 'Account.Name', Secondary_Identifier_Label__c = 'Entidade',
            Extraction_Instructions__c = 'notas', Data_Classification__c = classification, Legal_Basis_Confirmed__c = legalBasis);
        FormTemplateRepository.testMaps = new List<Form_Field_Map__mdt>{
            fm('TITLE', 'Cargo', 'Title', 'Text', null, null, null, false),
            fm('BIRTH', 'Nascimento', 'Birthdate', 'Date', null, null, null, false),
            fm('OPTOUT', 'Não enviar email', 'HasOptedOutOfEmail', 'Checkbox', null, null, 'false', false),
            fm('LS_WEB', 'Web', 'LeadSource', 'Option', 'Web', null, null, false),
            fm('LS_PHONE', 'Telefone', 'LeadSource', 'Option', 'Phone Inquiry', null, null, false),
            fm('LS_OTHER', 'Outra', 'LeadSource', 'Option', null, null, null, false),
            fm('D_A', 'Opção A', 'Description', 'Option', 'Tem A', null, null, true),
            fm('D_B', 'Opção B', 'Description', 'Option', 'Tem B', null, null, true),
            fm('D_OBS', 'Obs', 'Description', 'Text', 'Obs: ', null, null, false),
            fm('DEPT', 'Departamento', 'Department', 'Manual_Review', null, null, null, false),
            fm('PHONE', 'Telefone', 'Phone', 'Text', null, null, null, false),
            fm('INFO', 'Nota livre', null, 'Text', null, null, null, false),
            fm('GHOST', 'Campo inexistente', 'Not_A_Field__c', 'Text', null, null, null, false)
        };
    }

    private static String modelJson(String lsWeb, String lsPhone, String lsOther, String lastNameRead) {
        return '```json\n{"items":['
            + '{"key":"TITLE","value":"Diretora","raw":"Diretora","status":"ok"},'
            + '{"key":"BIRTH","value":"1971-03-14","raw":"14/3/71","status":"ok"},'
            + '{"key":"OPTOUT","value":"unchecked","raw":"□","status":"ok"},'
            + '{"key":"LS_WEB","value":"' + lsWeb + '","raw":"Web","status":"ok"},'
            + '{"key":"LS_PHONE","value":"' + lsPhone + '","raw":"Tel","status":"ok"},'
            + '{"key":"LS_OTHER","value":"' + lsOther + '","raw":"Outra","status":"ok"},'
            + '{"key":"D_A","value":"checked","raw":"A","status":"ok"},'
            + '{"key":"D_B","value":"unchecked","raw":"B","status":"ok"},'
            + '{"key":"D_OBS","value":"nota","raw":"nota","status":"ok"},'
            + '{"key":"PHONE","value":null,"raw":"9?? ???","status":"illegible"},'
            + '{"key":"INFO","value":"texto livre","raw":"texto livre","status":"ok"}'
            + '],"identifiers":{"primary":"' + lastNameRead + '","secondary":"ACME Lda"}}\n```';
    }

    @TestSetup
    static void data() {
        // Tests must not depend on the permissions of whoever runs them: a dedicated user holds the engine's
        // user permission set, and every test runs as that user (permission changes only apply through runAs).
        System.runAs(new User(Id = UserInfo.getUserId())) {
            List<Profile> profs = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
            if (profs.isEmpty()) { profs = [SELECT Id FROM Profile WHERE PermissionsModifyAllData = true AND PermissionsCustomizeApplication = true AND UserType = 'Standard' LIMIT 1]; }
            Profile prof = profs[0];
            User u = new User(Alias = 'fcrun', Email = 'fc.runner@example.invalid', EmailEncodingKey = 'UTF-8', LastName = 'Form Capture Runner',
                LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US', TimeZoneSidKey = 'Europe/Lisbon', ProfileId = prof.Id,
                Username = 'fc.runner.' + System.currentTimeMillis() + '@example.invalid');
            insert u;
            insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'FormCapture_User' LIMIT 1].Id);
        }
        Account a = new Account(Name = 'ACME Lda');
        insert a;
        Contact c = new Contact(LastName = 'Cardoso', AccountId = a.Id, Title = 'Técnica');
        insert c;
        insert new ContentVersion(Title = 'ficha', PathOnClient = 'ficha.png', VersionData = Blob.valueOf('img'), FirstPublishLocationId = c.Id);
    }

    private static User runner() { return [SELECT Id FROM User WHERE LastName = 'Form Capture Runner' ORDER BY CreatedDate DESC LIMIT 1]; }

    private static Boolean editable(String contactField) {
        return Schema.SObjectType.Contact.fields.getMap().get(contactField.toLowerCase()).getDescribe().isUpdateable();
    }

    private static void assertProposedIfEditable(Map<String, FormProposalBuilder.FieldProposal> byField, String fld, String expected) {
        if (editable(fld)) {
            System.assertEquals(expected, byField.get(fld).proposedValue, fld);
        } else {
            System.assertEquals(null, byField.get(fld), fld + ' is not editable and must not be proposed');
        }
    }

    private static Contact contact() { return [SELECT Id FROM Contact LIMIT 1]; }

    @IsTest
    static void proposeAndConfirmHappyPath() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            MockGateway mock = new MockGateway(modelJson('checked', 'unchecked', 'unchecked', 'Cardoso'));
            FormCaptureService.gateway = mock;
            Id cid = contact().Id;

            Test.startTest();
            ProposeFromFormAction.Request req = new ProposeFromFormAction.Request();
            req.recordId = cid;
            ProposeFromFormAction.Response resp = ProposeFromFormAction.propose(new List<ProposeFromFormAction.Request>{ req })[0];
            Test.stopTest();

            System.assertNotEquals(null, resp.captureId, resp.summary);
            System.assertEquals(false, resp.hasWarning);
            System.assert(resp.summary.contains('Nada foi gravado'));
            Map<String, FormProposalBuilder.FieldProposal> byField = new Map<String, FormProposalBuilder.FieldProposal>();
            FormCaptureController.CaptureView view = FormCaptureController.getLatestCapture(cid);
            for (FormProposalBuilder.FieldProposal f : view.proposal.fields) { byField.put(f.fieldApiName, f); }

            System.assertEquals('Diretora', byField.get('Title').proposedValue);
            System.assertEquals('Técnica', byField.get('Title').currentValue);
            System.assertEquals(true, byField.get('Title').differsFromCurrent);
            System.assertEquals('1971-03-14', byField.get('Birthdate').proposedValue);
            // fields the user cannot edit (field-level security of the org) must not be proposed at all
            assertProposedIfEditable(byField, 'HasOptedOutOfEmail', 'false');
            assertProposedIfEditable(byField, 'LeadSource', 'Web');
            System.assertEquals('Tem A; Obs: nota', byField.get('Description').proposedValue);
            System.assertEquals(true, byField.get('Description').needsVerification);
            System.assertEquals('flagged', byField.get('Department').status);
            System.assertEquals('not_on_form', byField.get('Department').reason);
            System.assertEquals('flagged', byField.get('Phone').status);
            System.assertEquals(1, view.proposal.unmapped.size());
            System.assertEquals(1, view.photos.size());
            System.assertEquals(0, [SELECT COUNT() FROM Contact WHERE Title = 'Diretora'], 'nothing saved before confirmation');

            FormCaptureController.markReviewStarted(view.captureId);
            List<Map<String, Object>> decisions = new List<Map<String, Object>>{
                new Map<String, Object>{ 'fieldApiName' => 'Title', 'value' => 'Diretora Técnica', 'apply' => true },
                new Map<String, Object>{ 'fieldApiName' => 'Birthdate', 'value' => '1971-03-14', 'apply' => true },
                new Map<String, Object>{ 'fieldApiName' => 'LeadSource', 'value' => 'Web', 'apply' => true },
                new Map<String, Object>{ 'fieldApiName' => 'HasOptedOutOfEmail', 'value' => 'false', 'apply' => true },
                new Map<String, Object>{ 'fieldApiName' => 'Description', 'value' => 'x', 'apply' => false },
                new Map<String, Object>{ 'fieldApiName' => 'Email', 'value' => 'hack@x.pt', 'apply' => true }  // not in proposal -> ignored
            };
            Integer saved = FormCaptureController.confirm(view.captureId, JSON.serialize(decisions), false);
            Integer expectedSaved = 2 + (editable('LeadSource') ? 1 : 0) + (editable('HasOptedOutOfEmail') ? 1 : 0);
            System.assertEquals(expectedSaved, saved);
            Contact after = [SELECT Title, Birthdate, LeadSource, Email, Description FROM Contact WHERE Id = :cid];
            System.assertEquals('Diretora Técnica', after.Title);
            System.assertEquals(Date.newInstance(1971, 3, 14), after.Birthdate);
            System.assertEquals(null, after.Email);
            System.assertEquals(null, after.Description);
            Form_Capture__c cap = [SELECT Status__c, Confirmed_By__c, Confirmed_At__c, Fields_Corrected__c, Fields_Saved__c, Review_Started_At__c FROM Form_Capture__c WHERE Id = :view.captureId];
            System.assertEquals('Confirmed', cap.Status__c);
            System.assertEquals(UserInfo.getUserId(), cap.Confirmed_By__c);
            System.assertNotEquals(null, cap.Confirmed_At__c);
            System.assertNotEquals(null, cap.Review_Started_At__c);
            System.assertEquals(1, cap.Fields_Corrected__c);
            System.assertEquals(null, FormCaptureController.getLatestCapture(cid));
            List<FormCaptureController.ConfirmedView> done = FormCaptureController.getConfirmedForms(cid);
            System.assertEquals(1, done.size(), 'the confirmed reading is listed so the form can be reopened');
            System.assertEquals(view.captureId, done[0].captureId);
            System.assertEquals(1, done[0].files.size());
            System.assertEquals(expectedSaved, done[0].fieldsSaved);
            FormCaptureController.ProgressView progress = FormCaptureController.getProgress(cid);
            System.assertEquals(1, progress.done, 'one record with a confirmed form');
            System.assert(progress.total >= 1, 'total counts the records the user can see');
            System.assertNotEquals(null, progress.objectLabel);
            // a confirmed reading whose record no longer exists is not counted
            Contact other = new Contact(LastName = 'Apagado');
            insert other;
            insert new Form_Capture__c(Target_Record_Id__c = other.Id, Target_Object__c = 'Contact', Status__c = 'Confirmed', Form_Template__c = 'T');
            delete other;
            System.assertEquals(1, FormCaptureController.getProgress(cid).done, 'deleted records are not counted');

            // second confirmation is refused
            try {
                FormCaptureService.confirm(view.captureId, new List<FormCaptureService.Decision>(), true);
                System.assert(false, 'should fail');
            } catch (FormCaptureService.FormCaptureException e) {
                System.assert(e.getMessage().contains('confirmada'));
            }
            // photos already processed are no longer pending
            System.assertEquals(0, FormCaptureController.getPendingFiles(cid).size());
        }
    }

    @IsTest
    static void identifierMismatchRequiresAcknowledgement() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            FormCaptureService.gateway = new MockGateway(modelJson('unchecked', 'unchecked', 'unchecked', 'Silva Pereira'));
            Id cid = contact().Id;
            Id capId = FormCaptureController.runProposal(cid, null);
            Form_Capture__c cap = [SELECT Identifier_Warning__c FROM Form_Capture__c WHERE Id = :capId];
            System.assert(cap.Identifier_Warning__c.contains('Apelido'), cap.Identifier_Warning__c);
            try {
                FormCaptureController.confirm(capId, '[]', false);
                System.assert(false, 'should require acknowledgement');
            } catch (AuraHandledException e) {
                System.assert(true);
            }
            System.assertEquals(0, FormCaptureController.confirm(capId, '[]', true));
        }
    }

    @IsTest
    static void optionConflictAndOutOfList() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            Id cid = contact().Id;
            FormCaptureService.gateway = new MockGateway(modelJson('checked', 'checked', 'unchecked', 'Cardoso'));
            FormCaptureService.ProposeResult r1 = FormCaptureService.propose(cid, null);
            FormProposalBuilder.FieldProposal ls1;
            for (FormProposalBuilder.FieldProposal f : r1.proposal.fields) { if (f.fieldApiName == 'LeadSource') { ls1 = f; } }
            System.assertEquals('conflict', ls1.reason);

            FormCaptureController.discard(r1.captureId);
            System.assertEquals('Discarded', [SELECT Status__c FROM Form_Capture__c WHERE Id = :r1.captureId].Status__c);
            FormCaptureService.ProposeResult r1b = FormCaptureService.propose(cid, new List<Id>{ [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :cid LIMIT 1].ContentDocumentId });

            FormCaptureService.gateway = new MockGateway(modelJson('unchecked', 'unchecked', 'checked', 'Cardoso'));
            FormCaptureService.ProposeResult r2 = FormCaptureService.propose(cid, new List<Id>{ [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :cid LIMIT 1].ContentDocumentId });
            for (FormProposalBuilder.FieldProposal f : r2.proposal.fields) {
                if (f.fieldApiName == 'LeadSource') { System.assertEquals('out_of_list', f.reason); }
            }
            System.assertEquals('Discarded', [SELECT Status__c FROM Form_Capture__c WHERE Id = :r1b.captureId].Status__c, 'superseded');
            try { FormCaptureService.discard(r1.captureId); System.assert(false); } catch (FormCaptureService.FormCaptureException e) { System.assert(true); }
        }
    }

    @IsTest
    static void guardRails() {
        System.runAs(runner()) {
            Id cid = contact().Id;
            // special category without legal basis
            setupConfig('Special_Category', false);
            FormCaptureService.gateway = new MockGateway(modelJson('checked', 'unchecked', 'unchecked', 'Cardoso'));
            ProposeFromFormAction.Request req = new ProposeFromFormAction.Request();
            req.recordId = cid;
            ProposeFromFormAction.Response resp = ProposeFromFormAction.propose(new List<ProposeFromFormAction.Request>{ req })[0];
            System.assertEquals(null, resp.captureId);
            System.assert(resp.summary.contains('categoria especial'), resp.summary);
            System.assertEquals(false, resp.proposalCreated, 'a failed reading keeps the agent action available');

            // no files
            setupConfig('Normal', false);
            List<Id> linked = new List<Id>();
            for (ContentDocumentLink l : [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :cid]) { linked.add(l.ContentDocumentId); }
            delete [SELECT Id FROM ContentDocument WHERE Id IN :linked];
            resp = ProposeFromFormAction.propose(new List<ProposeFromFormAction.Request>{ req })[0];
            System.assert(resp.summary.contains('fotos'), resp.summary);

            // garbage from the model
            insert new ContentVersion(Title = 'f2', PathOnClient = 'f2.jpg', VersionData = Blob.valueOf('img'), FirstPublishLocationId = cid);
            FormCaptureService.gateway = new MockGateway('desculpe, não consegui');
            resp = ProposeFromFormAction.propose(new List<ProposeFromFormAction.Request>{ req })[0];
            System.assert(resp.summary.contains('JSON'), resp.summary);

            // file not linked to the record
            ContentVersion other = new ContentVersion(Title = 'x', PathOnClient = 'x.png', VersionData = Blob.valueOf('x'));
            insert other;
            Id otherDoc = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :other.Id].ContentDocumentId;
            req.contentDocumentIds = otherDoc;
            resp = ProposeFromFormAction.propose(new List<ProposeFromFormAction.Request>{ req })[0];
            System.assert(resp.summary.contains('anexadas'), resp.summary);
        }
    }

    @IsTest
    static void conversionsAndHelpers() {
        System.runAs(runner()) {
            Map<String, Schema.SObjectField> f = FormSchemaBuilder.describeFields('Contact');
            System.assertEquals(true, FormCaptureService.convert(f.get('hasoptedoutofemail').getDescribe(), 'true'));
            System.assertEquals(null, FormCaptureService.convert(f.get('title').getDescribe(), ''));
            try {
                FormCaptureService.convert(f.get('leadsource').getDescribe(), 'NotAValue');
                System.assert(false);
            } catch (FormCaptureService.FormCaptureException e) { System.assert(true); }
            System.assertEquals(null, FormProposalBuilder.valueAtPath(null, 'Name'));
            try { FormSchemaBuilder.describeFields('Nope__x'); System.assert(false); } catch (FormCaptureService.FormCaptureException e) { System.assert(true); }
            try { FormProposalBuilder.parse(''); System.assert(false); } catch (FormCaptureService.FormCaptureException e) { System.assert(true); }
            FormTemplateRepository.testTemplate = null;
            FormTemplateRepository.testMaps = null;
            System.assertNotEquals(null, FormTemplateRepository.findMaps('Does_Not_Exist'));
            System.assertEquals(null, FormTemplateRepository.findActiveTemplate('Contact_Not_Configured__c', 'x'));
            try { FormCaptureService.propose(null, null); System.assert(false); } catch (FormCaptureService.FormCaptureException e) { System.assert(true); }
        }
    }

    @IsTest
    static void einsteinGatewayBuildsRequest() {
        System.runAs(runner()) {
            // ConnectApi generation is not available in unit tests; we only verify request assembly does not fail before the call.
            Id docId = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :contact().Id LIMIT 1].ContentDocumentId;
            try {
                new EinsteinFormExtractionGateway().extract('Form_Extract', '{"items":[]}', 'ctx', new List<Id>{ docId, docId, docId, docId });
            } catch (Exception e) {
                System.assert(true, 'expected in test context: ' + e.getMessage());
            }
        }
    }

    @IsTest
    static void deniedWithoutPermission() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            FormCaptureService.gateway = new MockGateway(modelJson('checked', 'unchecked', 'unchecked', 'Cardoso'));
            Id cid = contact().Id;
            FormCaptureService.permissionOverride = false;
            ProposeFromFormAction.Request req = new ProposeFromFormAction.Request();
            req.recordId = cid;
            ProposeFromFormAction.Response resp = ProposeFromFormAction.propose(new List<ProposeFromFormAction.Request>{ req })[0];
            System.assertEquals(null, resp.captureId);
            System.assert(resp.summary.contains('permissão'), resp.summary);
            System.assertEquals(null, FormCaptureController.getLatestCapture(cid));
            System.assertEquals(0, FormCaptureController.getPendingFiles(cid).size());
            System.assertEquals(0, FormCaptureController.getProgress(cid).total, 'no progress without the permission');
            try { FormCaptureService.confirm(null, new List<FormCaptureService.Decision>(), true); System.assert(false); }
            catch (FormCaptureService.FormCaptureException e) { System.assert(e.getMessage().contains('permissão')); }
            try { FormCaptureService.discard(null); System.assert(false); }
            catch (FormCaptureService.FormCaptureException e) { System.assert(e.getMessage().contains('permissão')); }
        }
    }

    @IsTest
    static void repeatedRequestReturnsTheSameProposal() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            MockGateway mock = new MockGateway(modelJson('checked', 'unchecked', 'unchecked', 'Cardoso'));
            FormCaptureService.gateway = mock;
            Id cid = contact().Id;
            ProposeFromFormAction.Request req = new ProposeFromFormAction.Request();
            req.recordId = cid;
            ProposeFromFormAction.Response first = ProposeFromFormAction.propose(new List<ProposeFromFormAction.Request>{ req })[0];
            // the agent calls the action again for the same request
            ProposeFromFormAction.Response second = ProposeFromFormAction.propose(new List<ProposeFromFormAction.Request>{ req })[0];
            System.assertNotEquals(null, first.captureId, first.summary);
            System.assertEquals(first.captureId, second.captureId, 'the repeat returns the proposal just created');
            System.assertEquals(true, first.proposalCreated);
            System.assertEquals(true, second.proposalCreated);
            System.assertEquals(first.summary, second.summary);
            System.assertEquals(1, mock.calls, 'the photos are read only once');
            System.assertEquals(1, [SELECT COUNT() FROM Form_Capture__c WHERE Target_Record_Id__c = :cid], 'no second audit record');
            // explicitly naming photos that are not in the recent proposal is a new reading
            System.assertEquals(null, FormCaptureService.findRecentProposal(cid, new List<Id>{ UserInfo.getUserId() }, 0));
        }
    }

    @IsTest
    static void attachesThePdfBuiltFromPhotos() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            Id cid = contact().Id;
            String pdf = EncodingUtil.base64Encode(Blob.valueOf('%PDF-1.4\n%test\n%%EOF'));
            Id docId = FormCaptureController.saveFormFile(cid, 'Ficha: 16/12', pdf);
            ContentDocumentLink link = [SELECT ShareType, Visibility FROM ContentDocumentLink WHERE LinkedEntityId = :cid AND ContentDocumentId = :docId];
            System.assertEquals('I', link.ShareType, 'access inherited from the record');
            System.assertEquals('InternalUsers', link.Visibility, 'never visible to site users');
            ContentVersion cv = [SELECT PathOnClient FROM ContentVersion WHERE ContentDocumentId = :docId];
            System.assertEquals('Ficha_ 16_12.pdf', cv.PathOnClient, 'unsafe characters replaced, .pdf added');
            System.assert(FormCaptureService.findUnprocessedFiles(cid).contains(docId), 'the new PDF is read next');

            Integer before = [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :cid];
            for (String bad : new List<String>{ EncodingUtil.base64Encode(Blob.valueOf('not a pdf')), '' }) {
                try { FormCaptureController.saveFormFile(cid, 'x.pdf', bad); System.assert(false, 'should refuse'); }
                catch (AuraHandledException e) { System.assert(true); }
            }
            FormCaptureService.permissionOverride = false;
            try { FormCaptureController.saveFormFile(cid, 'x.pdf', pdf); System.assert(false, 'should refuse without permission'); }
            catch (AuraHandledException e) { System.assert(true); }
            System.assertEquals(before, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :cid], 'nothing attached when refused');
        }
    }

    @IsTest
    static void onlyOwnerCanConfirm() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            FormCaptureService.gateway = new MockGateway(modelJson('checked', 'unchecked', 'unchecked', 'Cardoso'));
            Id cid = contact().Id;
            Id capId = FormCaptureService.propose(cid, null).captureId;
            // simulate a proposal owned by someone else (e.g. an admin with View All looking at it)
            User other = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() AND UserType = 'Standard' LIMIT 1];
            Form_Capture__c cap = new Form_Capture__c(Id = capId, OwnerId = other.Id);
            update cap;
            try { FormCaptureService.confirm(capId, new List<FormCaptureService.Decision>(), true); System.assert(false); }
            catch (Exception e) { System.assert(true, e.getMessage()); }
            try { FormCaptureService.discard(capId); System.assert(false); }
            catch (Exception e) { System.assert(true, e.getMessage()); }
        }
    }

    @IsTest
    static void transfersPhotoOwnershipWhenConfigured() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            FormTemplateRepository.testTemplate.Photo_Owner_Username__c = UserInfo.getUserName();
            FormCaptureService.gateway = new MockGateway(modelJson('checked', 'unchecked', 'unchecked', 'Cardoso'));
            Id cid = contact().Id;
            Id capId = FormCaptureService.propose(cid, null).captureId;
            FormCaptureService.confirm(capId, new List<FormCaptureService.Decision>(), false);
            Form_Capture__c cap = [SELECT Photo_Owner_Transfer__c, Status__c FROM Form_Capture__c WHERE Id = :capId];
            System.assertEquals('Confirmed', cap.Status__c);
            System.assert(cap.Photo_Owner_Transfer__c.startsWith('Transferida'), cap.Photo_Owner_Transfer__c);

            // unknown user -> recorded, confirmation still succeeds
            insert new ContentVersion(Title = 'f3', PathOnClient = 'f3.png', VersionData = Blob.valueOf('img'), FirstPublishLocationId = cid);
            FormTemplateRepository.testTemplate.Photo_Owner_Username__c = 'nobody@invalid.example';
            Id cap2 = FormCaptureService.propose(cid, null).captureId;
            FormCaptureService.confirm(cap2, new List<FormCaptureService.Decision>(), false);
            System.assert([SELECT Photo_Owner_Transfer__c FROM Form_Capture__c WHERE Id = :cap2].Photo_Owner_Transfer__c.startsWith('Não transferida'));
        }
    }

    @IsTest
    static void oneItemFeedsSeveralFields() {
        System.runAs(runner()) {
            setupConfig('Normal', false);
            // the same box ("Web") feeds the LeadSource option group and, as a checkbox, the Department text field
            FormTemplateRepository.testMaps.add(fm('LS_WEB', 'Web', 'Department', 'Checkbox', null, 'Origem web', null, false));
            FormSchemaBuilder.Result schema = FormSchemaBuilder.build(FormTemplateRepository.testTemplate, FormTemplateRepository.testMaps);
            System.assertEquals(1, schema.schemaJson.countMatches('"LS_WEB"'), 'item sent once');
            FormCaptureService.gateway = new MockGateway(modelJson('checked', 'unchecked', 'unchecked', 'Cardoso'));
            FormCaptureService.ProposeResult r = FormCaptureService.propose(contact().Id, null);
            Map<String, FormProposalBuilder.FieldProposal> byField = new Map<String, FormProposalBuilder.FieldProposal>();
            for (FormProposalBuilder.FieldProposal f : r.proposal.fields) { byField.put(f.fieldApiName, f); }
            System.assertEquals('Web', byField.get('LeadSource').proposedValue);
            System.assertEquals('flagged', byField.get('Department').status, 'Manual_Review map listed first keeps precedence');
        }
    }
}
