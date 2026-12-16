/**
 * Agentforce action: reads the form photos attached to the open record and creates a proposal.
 * It never writes to the record, never creates or searches records.
 */
public with sharing class ProposeFromFormAction {
    public class Request {
        @InvocableVariable(label='Record Id' description='Id do registo aberto' required=true)
        public String recordId;
        @InvocableVariable(label='Content Document Ids' description='Opcional: IDs das fotos separados por vírgula')
        public String contentDocumentIds;
    }
    public class Response {
        @InvocableVariable(label='Capture Id' description='Id da proposta criada')
        public String captureId;
        @InvocableVariable(label='Summary' description='Resumo da proposta para o utilizador')
        public String summary;
        @InvocableVariable(label='Has Warning' description='Verdadeiro se o identificador da ficha não corresponde ao registo')
        public Boolean hasWarning;
        @InvocableVariable(label='Proposal Created' description='Verdadeiro se a proposta foi criada (ou já existia para este pedido); falso se falhou')
        public Boolean proposalCreated;
    }

    @InvocableMethod(label='Propor valores a partir de ficha em papel' description='Lê as fotos da ficha anexadas ao registo aberto e cria uma proposta para revisão. Nunca grava no registo.')
    public static List<Response> propose(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request r : requests) {
            Response resp = new Response();
            try {
                List<Id> docs = new List<Id>();
                if (String.isNotBlank(r.contentDocumentIds)) {
                    for (String s : r.contentDocumentIds.split(',')) {
                        if (String.isNotBlank(s)) { docs.add(Id.valueOf(s.trim())); }
                    }
                }
                FormCaptureService.ProposeResult res = FormCaptureService.proposeOnce(Id.valueOf(r.recordId.trim()), docs);
                resp.captureId = res.captureId;
                resp.summary = res.summary;
                resp.hasWarning = res.hasWarning;
                resp.proposalCreated = res.captureId != null;
            } catch (Exception e) {
                resp.summary = 'Não foi possível criar a proposta: ' + e.getMessage();
                resp.hasWarning = false;
                resp.proposalCreated = false;
            }
            out.add(resp);
        }
        return out;
    }
}
