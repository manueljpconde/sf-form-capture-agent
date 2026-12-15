/**
 * Abstraction over the LLM call so the engine can be unit tested and
 * so an alternative reader (e.g. Document AI) can be plugged in.
 */
public interface FormExtractionGateway {
    /**
     * @param templateName  Prompt Template DeveloperName
     * @param fieldSchema   JSON schema of the items to read
     * @param context       Free-text context (current identifiers)
     * @param documentIds   ContentDocument Ids of the photos/scans (1..3)
     * @return raw model text (expected JSON)
     */
    String extract(String templateName, String fieldSchema, String context, List<Id> documentIds);
}
