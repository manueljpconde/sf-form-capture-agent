/**
 * Builds the item schema sent to the model:
 * mapped items whose target field the current user can edit (FLS),
 * plus unmapped informational items. Manual_Review items are never sent.
 */
public with sharing class FormSchemaBuilder {
    public class Result {
        public String schemaJson;
        public List<Form_Field_Map__mdt> usableMaps = new List<Form_Field_Map__mdt>();
        public Set<String> skippedNoAccess = new Set<String>();
    }

    public static Result build(Form_Template__mdt tmpl, List<Form_Field_Map__mdt> maps) {
        Result res = new Result();
        Map<String, Schema.SObjectField> fields = describeFields(tmpl.Object_API_Name__c);
        List<Object> items = new List<Object>();
        Set<String> sentKeys = new Set<String>();   // one item on the form can feed several fields: send it to the model once
        for (Form_Field_Map__mdt m : maps) {
            if (String.isNotBlank(m.Field_API_Name__c)) {
                Schema.SObjectField f = fields.get(m.Field_API_Name__c.toLowerCase());
                if (f == null || !f.getDescribe().isUpdateable()) {
                    res.skippedNoAccess.add(m.Field_API_Name__c);
                    continue;
                }
            }
            res.usableMaps.add(m);
            if (m.Item_Type__c == 'Manual_Review' || sentKeys.contains(m.Item_Key__c)) {
                continue;
            }
            sentKeys.add(m.Item_Key__c);
            Map<String, Object> item = new Map<String, Object>{
                'key' => m.Item_Key__c,
                'label_on_form' => m.Form_Label__c + (String.isNotBlank(m.Section__c) ? ' (secção: ' + m.Section__c + ')' : ''),
                'type' => toModelType(m.Item_Type__c)
            };
            if (String.isNotBlank(m.Hint__c)) {
                item.put('hint', m.Hint__c);
            }
            items.add(item);
        }
        List<Object> identifiers = new List<Object>();
        if (String.isNotBlank(tmpl.Identifier_Label_On_Form__c)) {
            identifiers.add(new Map<String, Object>{ 'key' => 'primary', 'label_on_form' => tmpl.Identifier_Label_On_Form__c });
        }
        if (String.isNotBlank(tmpl.Secondary_Identifier_Label__c)) {
            identifiers.add(new Map<String, Object>{ 'key' => 'secondary', 'label_on_form' => tmpl.Secondary_Identifier_Label__c });
        }
        Map<String, Object> schemaMap = new Map<String, Object>{ 'items' => items, 'identifiers' => identifiers };
        if (String.isNotBlank(tmpl.Extraction_Instructions__c)) {
            schemaMap.put('form_notes', tmpl.Extraction_Instructions__c);
        }
        res.schemaJson = JSON.serialize(schemaMap);
        return res;
    }

    public static Map<String, Schema.SObjectField> describeFields(String objectApiName) {
        Schema.SObjectType t = Schema.getGlobalDescribe().get(objectApiName);
        if (t == null) {
            throw new FormCaptureService.FormCaptureException('Objeto desconhecido: ' + objectApiName);
        }
        return t.getDescribe().fields.getMap();
    }

    private static String toModelType(String itemType) {
        switch on itemType {
            when 'Option', 'Checkbox' { return 'checkbox'; }
            when 'Number' { return 'number'; }
            when 'Date' { return 'date'; }
            when else { return 'text'; }
        }
    }
}
