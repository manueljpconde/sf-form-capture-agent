/**
 * Orchestrates: template lookup -> schema -> model -> proposal -> Form_Capture__c.
 * Never writes to the target record; only confirm() does, in USER_MODE.
 */
public with sharing class FormCaptureService {
    public class FormCaptureException extends Exception {}

    public static final String DEFAULT_TEMPLATE = 'Form_Extract';
    public static final Set<String> FILE_TYPES = new Set<String>{ 'PDF', 'JPG', 'JPEG', 'PNG', 'HEIC', 'WEBP', 'GIF', 'TIF', 'TIFF' };
    @TestVisible private static FormExtractionGateway gateway = new EinsteinFormExtractionGateway();

    /** Custom permission that grants use of the agent and the review component (S7). */
    public static final String USE_PERMISSION = 'Form_Capture_Use';
    // Tests switch the permission check on and off without assigning permission sets
    @TestVisible private static Boolean permissionOverride;

    public static Boolean canUse() {
        return permissionOverride != null ? permissionOverride : FeatureManagement.checkPermission(USE_PERMISSION);
    }

    public static void assertCanUse() {
        if (!canUse()) {
            throw new FormCaptureException('Não tem permissão para usar o agente "Preencher a partir de Ficha". Fale com o administrador.');
        }
    }

    public class ProposeResult {
        public Id captureId;
        public String summary;
        public Boolean hasWarning = false;
        public FormProposalBuilder.Proposal proposal;
    }

    public static ProposeResult propose(Id recordId, List<Id> documentIds) {
        return propose(recordId, documentIds, false);
    }

    /** Entry point for the agent: a repeated call for the same request returns the proposal just created. */
    public static ProposeResult proposeOnce(Id recordId, List<Id> documentIds) {
        return propose(recordId, documentIds, true);
    }

    private static ProposeResult propose(Id recordId, List<Id> documentIds, Boolean reuseRecent) {
        assertCanUse();
        if (recordId == null) {
            throw new FormCaptureException('Falta o registo de destino.');
        }
        String objectName = recordId.getSObjectType().getDescribe().getName();
        Form_Template__mdt tmpl = FormTemplateRepository.findActiveTemplate(objectName, null);
        if (tmpl == null) {
            throw new FormCaptureException('Não há nenhuma ficha configurada para ' + objectName + '.');
        }
        if (tmpl.Data_Classification__c == 'Special_Category' && !tmpl.Legal_Basis_Confirmed__c) {
            throw new FormCaptureException('Esta ficha contém dados de categoria especial: a base jurídica e o DPIA ainda não foram confirmados pelo administrador.');
        }
        if (!recordId.getSObjectType().getDescribe().isUpdateable()) {
            throw new FormCaptureException('Não tem permissão para editar registos deste tipo.');
        }

        List<Form_Field_Map__mdt> maps = FormTemplateRepository.findMaps(tmpl.DeveloperName);
        FormSchemaBuilder.Result schema = FormSchemaBuilder.build(tmpl, maps);
        SObject record = loadRecord(recordId, tmpl, schema.usableMaps);   // also enforces record access

        // The agent may call the action more than once for a single request. A repeat by the same user, on the
        // same record and photos, within a short window returns the proposal just created: no second reading
        // (model cost), no new audit record, and the user does not get a confusing "no photos" answer.
        // A reading started from the review component always reads again (the user asked for it).
        if (reuseRecent) {
            ProposeResult repeat = findRecentProposal(recordId, documentIds, schema.skippedNoAccess.size());
            if (repeat != null) {
                return repeat;
            }
        }

        List<Id> docs = (documentIds == null || documentIds.isEmpty()) ? findUnprocessedFiles(recordId) : documentIds;
        if (docs.isEmpty()) {
            throw new FormCaptureException('Não encontrei fotos da ficha neste registo. Carregue-as primeiro no componente "Revisão de Ficha".');
        }
        if (docs.size() > EinsteinFormExtractionGateway.FILE_INPUTS.size()) {
            docs = new List<Id>{ docs[0], docs[1], docs[2] };
        }
        assertFilesLinked(recordId, docs);

        String templateName = String.isNotBlank(tmpl.Prompt_Template__c) ? tmpl.Prompt_Template__c : DEFAULT_TEMPLATE;
        Long t0 = System.currentTimeMillis();
        String raw = gateway.extract(templateName, schema.schemaJson, buildContext(tmpl, record), docs);
        Decimal secs = (System.currentTimeMillis() - t0) / 1000.0;

        FormProposalBuilder.Proposal proposal = FormProposalBuilder.build(tmpl, schema.usableMaps, raw, record);

        Form_Capture__c cap = new Form_Capture__c(
            Target_Record_Id__c = recordId,
            Target_Object__c = objectName,
            Form_Template__c = tmpl.DeveloperName,
            Status__c = 'Proposed',
            Proposal_JSON__c = JSON.serialize(proposal).left(131072),
            Raw_Model_Output__c = raw == null ? null : raw.left(131072),
            Photo_Document_Ids__c = String.join(docs, ','),
            Identifier_Warning__c = proposal.identifierWarning == null ? null : proposal.identifierWarning.left(255),
            Fields_Proposed__c = proposal.proposedCount,
            Fields_Flagged__c = proposal.flaggedCount,
            Model_Used__c = templateName,
            Processing_Seconds__c = secs.setScale(1)
        );
        // The audit record is read-only for users (S5). It is written in system mode, only after the
        // checks above have run in user mode: permission, record access, edit rights and file links.
        List<Form_Capture__c> older = [SELECT Id FROM Form_Capture__c
                                       WHERE Target_Record_Id__c = :recordId AND Status__c = 'Proposed' AND OwnerId = :UserInfo.getUserId() WITH USER_MODE];
        for (Form_Capture__c o : older) { o.Status__c = 'Discarded'; }
        if (!older.isEmpty()) { Database.update(older, AccessLevel.SYSTEM_MODE); }
        Database.insert(cap, AccessLevel.SYSTEM_MODE);

        ProposeResult res = new ProposeResult();
        res.captureId = cap.Id;
        res.proposal = proposal;
        res.hasWarning = proposal.identifierWarning != null;
        res.summary = buildSummary(proposal, schema.skippedNoAccess.size());
        return res;
    }

    /** Largest file the review component sends through Apex (base64 + blob must fit the 6 MB heap). */
    public static final Integer MAX_ATTACH_BYTES = 2700000;

    /**
     * Attaches a PDF built by the review component (form photos joined into one PDF, or a small scanned PDF)
     * to the record, with the same rules as a normal upload: internal users only, access inherited from the record.
     * Runs with the user's permissions; the user must be allowed to edit the record. The caller checks that the
     * content is a PDF (see FormCaptureController.saveFormFile).
     */
    public static Id attachFormFile(Id recordId, String fileName, Blob data) {
        assertCanUse();
        if (recordId == null || data == null || data.size() == 0) {
            throw new FormCaptureException('Falta o registo ou o ficheiro.');
        }
        if (data.size() > MAX_ATTACH_BYTES) {
            throw new FormCaptureException('O ficheiro é demasiado grande para este envio (máximo 2,7 MB).');
        }
        List<UserRecordAccess> acc = [SELECT RecordId, HasEditAccess FROM UserRecordAccess
                                      WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId];
        if (acc.isEmpty() || !acc[0].HasEditAccess) {
            throw new FormCaptureException('Não tem permissão para editar este registo.');
        }
        String name = String.isBlank(fileName) ? 'Ficha' : fileName.replaceAll('[\\\\/:*?"<>|]', '_').left(200);
        if (!name.toLowerCase().endsWith('.pdf')) { name += '.pdf'; }
        ContentVersion cv = new ContentVersion(Title = name.removeEndIgnoreCase('.pdf'), PathOnClient = name, VersionData = data);
        Database.insert(cv, AccessLevel.USER_MODE);
        Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
        Database.insert(new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = recordId, ShareType = 'I', Visibility = 'InternalUsers'),
                        AccessLevel.USER_MODE);
        return docId;
    }

    public static final Integer REPEAT_WINDOW_SECONDS = 120;

    @TestVisible
    private static ProposeResult findRecentProposal(Id recordId, List<Id> documentIds, Integer skipped) {
        Datetime since = Datetime.now().addSeconds(-REPEAT_WINDOW_SECONDS);
        List<Form_Capture__c> recent = [SELECT Id, Proposal_JSON__c, Photo_Document_Ids__c, Identifier_Warning__c FROM Form_Capture__c
                                        WHERE Target_Record_Id__c = :recordId AND Status__c = 'Proposed' AND OwnerId = :UserInfo.getUserId()
                                        AND CreatedDate >= :since WITH USER_MODE ORDER BY CreatedDate DESC LIMIT 1];
        if (recent.isEmpty()) {
            return null;
        }
        Form_Capture__c cap = recent[0];
        if (documentIds != null && !documentIds.isEmpty()) {
            Set<String> covered = new Set<String>(String.isBlank(cap.Photo_Document_Ids__c) ? new List<String>() : cap.Photo_Document_Ids__c.split(','));
            for (Id d : documentIds) {
                if (!covered.contains(String.valueOf(d))) { return null; }   // other photos: a genuinely new reading
            }
        }
        ProposeResult res = new ProposeResult();
        res.captureId = cap.Id;
        res.hasWarning = cap.Identifier_Warning__c != null;
        try {
            res.proposal = (FormProposalBuilder.Proposal) JSON.deserialize(cap.Proposal_JSON__c, FormProposalBuilder.Proposal.class);
            res.summary = buildSummary(res.proposal, skipped);
        } catch (Exception e) {
            res.summary = 'A proposta desta ficha já foi criada há instantes. Reveja e confirme no componente "Revisão de Ficha" desta página. Nada foi gravado.';
        }
        return res;
    }

    public static String buildSummary(FormProposalBuilder.Proposal p, Integer skipped) {
        Integer changes = 0;
        for (FormProposalBuilder.FieldProposal f : p.fields) {
            if (f.status == FormProposalBuilder.ST_OK && f.proposedValue != null && f.differsFromCurrent && f.currentValue != null) { changes++; }
        }
        String s = 'Proposta pronta: ' + p.proposedCount + ' campo(s) com valor proposto e ' + p.flaggedCount + ' assinalado(s) para preencher manualmente.';
        if (changes > 0) { s += ' ' + changes + ' campo(s) já têm um valor diferente no registo (o valor atual aparece ao lado).'; }
        if (skipped > 0) { s += ' ' + skipped + ' campo(s) da ficha foram ignorados por não ter permissão de edição.'; }
        if (p.identifierWarning != null) { s += ' ATENÇÃO: ' + p.identifierWarning + '. Confirme que é o registo certo.'; }
        s += ' Reveja e confirme no componente "Revisão de Ficha" desta página. Nada foi gravado.';
        return s;
    }

    private static String buildContext(Form_Template__mdt tmpl, SObject record) {
        return 'Registo atual: ' + tmpl.Object_API_Name__c;
    }

    public static SObject loadRecord(Id recordId, Form_Template__mdt tmpl, List<Form_Field_Map__mdt> maps) {
        Set<String> fields = new Set<String>{ 'Id' };
        for (Form_Field_Map__mdt m : maps) {
            if (String.isNotBlank(m.Field_API_Name__c)) { fields.add(m.Field_API_Name__c); }
        }
        for (String path : new List<String>{ tmpl.Identifier_Field__c, tmpl.Secondary_Identifier_Field__c }) {
            if (String.isNotBlank(path)) { fields.add(path); }
        }
        String soql = 'SELECT ' + String.join(new List<String>(fields), ',') + ' FROM ' + tmpl.Object_API_Name__c + ' WHERE Id = :recordId';
        List<SObject> rows = Database.queryWithBinds(soql, new Map<String, Object>{ 'recordId' => recordId }, AccessLevel.USER_MODE);
        if (rows.isEmpty()) {
            throw new FormCaptureException('Registo não encontrado ou sem acesso.');
        }
        return rows[0];
    }

    public static List<Id> findUnprocessedFiles(Id recordId) {
        Set<String> processed = new Set<String>();
        for (Form_Capture__c c : [SELECT Photo_Document_Ids__c FROM Form_Capture__c
                                  WHERE Target_Record_Id__c = :recordId AND Status__c IN ('Proposed', 'Confirmed') WITH USER_MODE]) {
            if (c.Photo_Document_Ids__c != null) { processed.addAll(c.Photo_Document_Ids__c.split(',')); }
        }
        List<Id> result = new List<Id>();
        for (ContentDocumentLink l : [SELECT ContentDocumentId, ContentDocument.FileType FROM ContentDocumentLink
                                      WHERE LinkedEntityId = :recordId WITH USER_MODE ORDER BY ContentDocument.CreatedDate ASC]) {
            if (FILE_TYPES.contains(l.ContentDocument.FileType?.toUpperCase()) && !processed.contains(l.ContentDocumentId)) {
                result.add(l.ContentDocumentId);
            }
        }
        return result;
    }

    private static void assertFilesLinked(Id recordId, List<Id> docs) {
        Set<Id> linked = new Set<Id>();
        for (ContentDocumentLink l : [SELECT ContentDocumentId FROM ContentDocumentLink
                                      WHERE LinkedEntityId = :recordId AND ContentDocumentId IN :docs WITH USER_MODE]) {
            linked.add(l.ContentDocumentId);
        }
        for (Id d : docs) {
            if (!linked.contains(d)) {
                throw new FormCaptureException('As fotos têm de estar anexadas a este registo.');
            }
        }
    }

    // ---------------- confirmation
    public class Decision {
        @AuraEnabled public String fieldApiName { get; set; }
        @AuraEnabled public String value { get; set; }
        @AuraEnabled public Boolean apply { get; set; }
    }

    public static Integer confirm(Id captureId, List<Decision> decisions, Boolean warningAcknowledged) {
        assertCanUse();
        Form_Capture__c cap = [SELECT Id, OwnerId, Target_Record_Id__c, Target_Object__c, Form_Template__c, Status__c, Proposal_JSON__c,
                                      Identifier_Warning__c, Photo_Document_Ids__c
                               FROM Form_Capture__c WHERE Id = :captureId WITH USER_MODE FOR UPDATE];
        assertOwner(cap);
        if (cap.Status__c != 'Proposed') {
            throw new FormCaptureException('Esta proposta já foi ' + (cap.Status__c == 'Confirmed' ? 'confirmada' : 'fechada') + '.');
        }
        if (cap.Identifier_Warning__c != null && warningAcknowledged != true) {
            throw new FormCaptureException('Tem de confirmar que leu o aviso de identificador antes de gravar.');
        }
        FormProposalBuilder.Proposal p = (FormProposalBuilder.Proposal) JSON.deserialize(cap.Proposal_JSON__c, FormProposalBuilder.Proposal.class);
        Map<String, FormProposalBuilder.FieldProposal> proposed = new Map<String, FormProposalBuilder.FieldProposal>();
        for (FormProposalBuilder.FieldProposal f : p.fields) { proposed.put(f.fieldApiName, f); }

        Id targetId = (Id) cap.Target_Record_Id__c;
        Map<String, Schema.SObjectField> describe = FormSchemaBuilder.describeFields(cap.Target_Object__c);
        SObject rec = targetId.getSObjectType().newSObject(targetId);
        Integer saved = 0, corrected = 0;
        for (Decision dcs : decisions) {
            if (dcs.apply != true || !proposed.containsKey(dcs.fieldApiName)) { continue; }   // only fields that were part of the proposal
            Schema.SObjectField f = describe.get(dcs.fieldApiName.toLowerCase());
            if (f == null || !f.getDescribe().isUpdateable()) { continue; }
            rec.put(f, convert(f.getDescribe(), dcs.value));
            saved++;
            if ((dcs.value ?? '') != (proposed.get(dcs.fieldApiName).proposedValue ?? '')) { corrected++; }
        }
        if (saved > 0) {
            Database.update(rec, AccessLevel.USER_MODE);
        }
        cap.Status__c = 'Confirmed';
        cap.Confirmed_By__c = UserInfo.getUserId();
        cap.Confirmed_At__c = System.now();
        cap.Fields_Saved__c = saved;
        cap.Fields_Corrected__c = corrected;
        cap.Photo_Owner_Transfer__c = transferPhotoOwnership(cap);
        Database.update(cap, AccessLevel.SYSTEM_MODE);   // audit fields are read-only for users (S5)
        return saved;
    }

    public static void discard(Id captureId) {
        assertCanUse();
        Form_Capture__c cap = [SELECT Id, OwnerId, Status__c FROM Form_Capture__c WHERE Id = :captureId WITH USER_MODE];
        assertOwner(cap);
        if (cap.Status__c != 'Proposed') { throw new FormCaptureException('Esta proposta já está fechada.'); }
        cap.Status__c = 'Discarded';
        Database.update(cap, AccessLevel.SYSTEM_MODE);
    }

    public static void markReviewStarted(Id captureId) {
        assertCanUse();
        Form_Capture__c cap = [SELECT Id, OwnerId, Review_Started_At__c FROM Form_Capture__c WHERE Id = :captureId WITH USER_MODE];
        assertOwner(cap);
        if (cap.Review_Started_At__c == null) {
            cap.Review_Started_At__c = System.now();
            Database.update(cap, AccessLevel.SYSTEM_MODE);
        }
    }

    /** Only the user who created a proposal can review, confirm or discard it (admins with View All can only read). */
    private static void assertOwner(Form_Capture__c cap) {
        if (cap.OwnerId != UserInfo.getUserId()) {
            throw new FormCaptureException('Só quem criou a proposta a pode rever, confirmar ou descartar.');
        }
    }

    /**
     * F2 (optional): when the Form Template names a photo owner, the photos stop belonging to the uploader,
     * so that leaving the team does not keep access to them. Best effort: the outcome is recorded on the capture.
     */
    @TestVisible
    private static String transferPhotoOwnership(Form_Capture__c cap) {
        if (String.isBlank(cap.Photo_Document_Ids__c)) { return null; }
        Form_Template__mdt tmpl = FormTemplateRepository.findActiveTemplate(cap.Target_Object__c, cap.Form_Template__c);
        if (tmpl == null || String.isBlank(tmpl.Photo_Owner_Username__c)) { return null; }
        List<User> owners = [SELECT Id, Name FROM User WHERE Username = :tmpl.Photo_Owner_Username__c AND IsActive = TRUE LIMIT 1];
        if (owners.isEmpty()) { return 'Não transferida: utilizador ' + tmpl.Photo_Owner_Username__c + ' inexistente ou inativo'; }
        try {
            List<ContentDocument> docs = [SELECT Id, OwnerId FROM ContentDocument WHERE Id IN :cap.Photo_Document_Ids__c.split(',')];
            for (ContentDocument d : docs) { d.OwnerId = owners[0].Id; }
            Database.update(docs, AccessLevel.SYSTEM_MODE);
            return ('Transferida para ' + owners[0].Name).left(255);
        } catch (Exception e) {
            return ('Não transferida: ' + e.getMessage()).left(255);
        }
    }

    public static Object convert(Schema.DescribeFieldResult d, String v) {
        if (String.isBlank(v)) { return null; }
        Schema.DisplayType t = d.getType();
        if (t == Schema.DisplayType.BOOLEAN) { return v.equalsIgnoreCase('true'); }
        if (t == Schema.DisplayType.DATE) { return Date.valueOf(v); }
        if (t == Schema.DisplayType.DATETIME) { return Datetime.valueOf(v); }
        if (t == Schema.DisplayType.INTEGER) { return Integer.valueOf(v); }
        if (t == Schema.DisplayType.DOUBLE || t == Schema.DisplayType.CURRENCY || t == Schema.DisplayType.PERCENT) { return Decimal.valueOf(v); }
        if (t == Schema.DisplayType.PICKLIST || t == Schema.DisplayType.MULTIPICKLIST) {
            Set<String> active = new Set<String>();
            for (Schema.PicklistEntry pe : d.getPicklistValues()) { if (pe.isActive()) { active.add(pe.getValue()); } }
            for (String part : v.split(';')) {
                if (!active.contains(part)) { throw new FormCaptureException('Valor inválido para ' + d.getLabel() + ': ' + part); }
            }
        }
        return v;
    }
}
