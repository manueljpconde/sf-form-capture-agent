/**
 * Calls a Prompt Builder template with file inputs through ConnectApi.
 * Runs in the context of the current user (Einstein Trust Layer applies).
 */
public with sharing class EinsteinFormExtractionGateway implements FormExtractionGateway {
    public static final List<String> FILE_INPUTS = new List<String>{ 'Input:Form_File', 'Input:Form_File_2', 'Input:Form_File_3' };

    public String extract(String templateName, String fieldSchema, String context, List<Id> documentIds) {
        ConnectApi.EinsteinPromptTemplateGenerationsInput input = new ConnectApi.EinsteinPromptTemplateGenerationsInput();
        input.isPreview = false;
        Map<String, ConnectApi.WrappedValue> params = new Map<String, ConnectApi.WrappedValue>();
        params.put('Input:Field_Schema', wrap(fieldSchema));
        if (String.isNotBlank(context)) {
            params.put('Input:Context', wrap(context));
        }
        for (Integer i = 0; i < documentIds.size() && i < FILE_INPUTS.size(); i++) {
            params.put(FILE_INPUTS[i], wrap(new Map<String, Object>{ 'id' => documentIds[i] }));
        }
        input.inputParams = params;
        input.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
        input.additionalConfig.applicationName = 'PromptBuilderPreview';
        ConnectApi.EinsteinPromptTemplateGenerationsRepresentation output =
            ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate(templateName, input);
        if (output == null || output.generations == null || output.generations.isEmpty()) {
            throw new FormCaptureService.FormCaptureException('O modelo não devolveu resposta.');
        }
        return output.generations[0].text;
    }

    private static ConnectApi.WrappedValue wrap(Object v) {
        ConnectApi.WrappedValue w = new ConnectApi.WrappedValue();
        w.value = v;
        return w;
    }
}
