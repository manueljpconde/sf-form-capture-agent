/**
 * Reads form configuration (Custom Metadata). Tests can inject in-memory records.
 */
public with sharing class FormTemplateRepository {
    @TestVisible private static Form_Template__mdt testTemplate;
    @TestVisible private static List<Form_Field_Map__mdt> testMaps;

    public static Form_Template__mdt findActiveTemplate(String objectApiName, String templateName) {
        if (testTemplate != null) {
            return testTemplate;
        }
        List<Form_Template__mdt> rows = [
            SELECT DeveloperName, MasterLabel, Object_API_Name__c, Version_Label__c, Active__c,
                   Identifier_Field__c, Identifier_Label_On_Form__c, Secondary_Identifier_Field__c,
                   Secondary_Identifier_Label__c, Extraction_Instructions__c, Prompt_Template__c,
                   Data_Classification__c, Legal_Basis_Confirmed__c, Photo_Owner_Username__c
            FROM Form_Template__mdt
            WHERE Object_API_Name__c = :objectApiName AND Active__c = TRUE
            ORDER BY DeveloperName
        ];
        if (String.isNotBlank(templateName)) {
            for (Form_Template__mdt t : rows) {
                if (t.DeveloperName == templateName) {
                    return t;
                }
            }
        }
        return rows.isEmpty() ? null : rows[0];
    }

    public static List<Form_Field_Map__mdt> findMaps(String templateDeveloperName) {
        if (testMaps != null) {
            return testMaps;
        }
        return [
            SELECT DeveloperName, Item_Key__c, Form_Label__c, Section__c, Field_API_Name__c, Item_Type__c,
                   Option_Value__c, Checked_Value__c, Unchecked_Value__c, Hint__c, Sort_Order__c, Active__c, Requires_Verification__c
            FROM Form_Field_Map__mdt
            WHERE Form_Template__r.DeveloperName = :templateDeveloperName AND Active__c = TRUE
            ORDER BY Sort_Order__c ASC NULLS LAST, DeveloperName
        ];
    }
}
