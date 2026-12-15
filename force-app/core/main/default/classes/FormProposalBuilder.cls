/**
 * Turns the raw model output into a per-field proposal, applying the safety rules:
 * - never infer: any doubtful item becomes empty + flagged;
 * - picklists only accept active values (otherwise flagged out_of_list);
 * - only fields editable by the user (FLS) are proposed;
 * - current value is always shown next to the proposed one.
 */
public with sharing class FormProposalBuilder {
    public static final String ST_OK = 'ok';
    public static final String ST_FLAG = 'flagged';
    public static final String ST_INFO = 'info';

    public class FieldProposal {
        @AuraEnabled public String fieldApiName;
        @AuraEnabled public String label;
        @AuraEnabled public String fieldType;
        @AuraEnabled public String currentValue;
        @AuraEnabled public String proposedValue;
        @AuraEnabled public String status;      // ok | flagged
        @AuraEnabled public String reason;      // illegible | uncertain | out_of_list | not_on_form | conflict | ...
        @AuraEnabled public String raw;         // text as read on the form
        @AuraEnabled public Boolean differsFromCurrent = false;
        @AuraEnabled public List<String> options = new List<String>();
        @AuraEnabled public Integer maxLength;
        @AuraEnabled public Boolean needsVerification = false;
    }

    public class InfoItem {
        @AuraEnabled public String label;
        @AuraEnabled public String raw;
    }

    public class Proposal {
        @AuraEnabled public List<FieldProposal> fields = new List<FieldProposal>();
        @AuraEnabled public List<InfoItem> unmapped = new List<InfoItem>();
        @AuraEnabled public Map<String, String> identifiersRead = new Map<String, String>();
        @AuraEnabled public String identifierWarning;
        @AuraEnabled public Integer proposedCount = 0;
        @AuraEnabled public Integer flaggedCount = 0;
    }

    private class ReadItem {
        String value;
        String raw;
        String status;
    }

    public static Proposal build(Form_Template__mdt tmpl, List<Form_Field_Map__mdt> maps, String rawModelText, SObject record) {
        Map<String, Object> parsed = parse(rawModelText);
        Map<String, ReadItem> read = new Map<String, ReadItem>();
        for (Object o : (List<Object>) (parsed.containsKey('items') ? parsed.get('items') : new List<Object>())) {
            Map<String, Object> m = (Map<String, Object>) o;
            ReadItem r = new ReadItem();
            r.value = m.get('value') == null ? null : String.valueOf(m.get('value')).trim();
            r.raw = m.get('raw') == null ? null : String.valueOf(m.get('raw'));
            r.status = m.get('status') == null ? 'uncertain' : String.valueOf(m.get('status'));
            read.put(String.valueOf(m.get('key')), r);
        }

        Map<String, Schema.SObjectField> describe = FormSchemaBuilder.describeFields(tmpl.Object_API_Name__c);
        Proposal p = new Proposal();

        // group maps by target field, preserving order
        List<String> order = new List<String>();
        Map<String, List<Form_Field_Map__mdt>> byField = new Map<String, List<Form_Field_Map__mdt>>();
        for (Form_Field_Map__mdt m : maps) {
            if (String.isBlank(m.Field_API_Name__c)) {
                ReadItem r = read.get(m.Item_Key__c);
                if (r != null && r.status == 'ok' && String.isNotBlank(r.value)) {
                    InfoItem info = new InfoItem();
                    info.label = m.Form_Label__c;
                    info.raw = r.value;
                    p.unmapped.add(info);
                }
                continue;
            }
            if (!byField.containsKey(m.Field_API_Name__c)) {
                byField.put(m.Field_API_Name__c, new List<Form_Field_Map__mdt>());
                order.add(m.Field_API_Name__c);
            }
            byField.get(m.Field_API_Name__c).add(m);
        }

        for (String fieldName : order) {
            Schema.SObjectField f = describe.get(fieldName.toLowerCase());
            if (f == null) {
                continue;
            }
            Schema.DescribeFieldResult d = f.getDescribe();
            FieldProposal fp = new FieldProposal();
            fp.fieldApiName = d.getName();
            fp.label = d.getLabel();
            fp.fieldType = String.valueOf(d.getType());
            fp.maxLength = d.getLength();
            Object cur = record == null ? null : record.get(d.getName());
            fp.currentValue = cur == null ? null : String.valueOf(cur);
            Set<String> active = new Set<String>();
            for (Schema.PicklistEntry pe : d.getPicklistValues()) {
                if (pe.isActive()) {
                    fp.options.add(pe.getValue());
                    active.add(pe.getValue());
                }
            }
            resolve(fp, byField.get(fieldName), read, d, active);
            if (fp.status == ST_OK && fp.proposedValue != null) {
                fp.differsFromCurrent = !normalizeForCompare(fp.proposedValue, fp.fieldType).equals(normalizeForCompare(fp.currentValue, fp.fieldType));
                p.proposedCount++;
            }
            if (fp.status == ST_FLAG) {
                p.flaggedCount++;
            }
            p.fields.add(fp);
        }

        if (parsed.get('identifiers') instanceof Map<String, Object>) {
            for (String k : ((Map<String, Object>) parsed.get('identifiers')).keySet()) {
                Object v = ((Map<String, Object>) parsed.get('identifiers')).get(k);
                p.identifiersRead.put(k, v == null ? null : String.valueOf(v));
            }
        }
        p.identifierWarning = checkIdentifiers(tmpl, p.identifiersRead, record);
        return p;
    }

    private static void resolve(FieldProposal fp, List<Form_Field_Map__mdt> maps, Map<String, ReadItem> read,
                                Schema.DescribeFieldResult d, Set<String> active) {
        Form_Field_Map__mdt first = maps[0];
        Schema.DisplayType t = d.getType();

        if (first.Item_Type__c == 'Manual_Review') {
            flag(fp, 'not_on_form', null);
            return;
        }

        for (Form_Field_Map__mdt m : maps) {
            if (m.Requires_Verification__c == true) { fp.needsVerification = true; }
        }

        // ----- composite text: several items (options and/or text) feeding one text field
        Boolean isTextField = t == Schema.DisplayType.STRING || t == Schema.DisplayType.TEXTAREA;
        if (isTextField && maps.size() > 1) {
            List<String> parts = new List<String>();
            Boolean doubtful = false;
            for (Form_Field_Map__mdt m : maps) {
                ReadItem r = read.get(m.Item_Key__c);
                if (m.Item_Type__c == 'Manual_Review') { continue; }
                if (r == null || r.status != 'ok') {
                    if (!(r != null && r.status == 'not_found' && m.Item_Type__c == 'Text')) { doubtful = true; }
                    continue;
                }
                if ((m.Item_Type__c == 'Option' || m.Item_Type__c == 'Checkbox') && r.value == 'checked') {
                    parts.add(String.isNotBlank(m.Option_Value__c) ? m.Option_Value__c : m.Form_Label__c);
                } else if (m.Item_Type__c != 'Option' && m.Item_Type__c != 'Checkbox' && String.isNotBlank(r.value)) {
                    parts.add((String.isNotBlank(m.Option_Value__c) ? m.Option_Value__c : m.Form_Label__c + ': ') + r.value);
                }
            }
            String joined = String.join(parts, '; ');
            fp.raw = joined;
            if (doubtful) { fp.needsVerification = true; }
            if (String.isBlank(joined)) { fp.status = ST_OK; fp.reason = 'none_marked'; return; }
            proposeTyped(fp, joined, t, d);
            return;
        }

        // ----- option group (several boxes on one line for the same field)
        if (first.Item_Type__c == 'Option') {
            List<String> checkedValues = new List<String>();
            List<String> raws = new List<String>();
            Boolean doubtful = false;
            Boolean outOfList = false;
            for (Form_Field_Map__mdt m : maps) {
                ReadItem r = read.get(m.Item_Key__c);
                if (r == null || r.value == null || r.status != 'ok') {
                    doubtful = true;
                    continue;
                }
                if (r.value == 'checked') {
                    raws.add(m.Form_Label__c);
                    if (String.isBlank(m.Option_Value__c)) {
                        outOfList = true;
                    } else {
                        checkedValues.add(m.Option_Value__c);
                    }
                }
            }
            fp.raw = String.join(raws, '; ');
            if (outOfList) { flag(fp, 'out_of_list', fp.raw); return; }
            if (doubtful) { flag(fp, 'uncertain', fp.raw); return; }
            if (checkedValues.isEmpty()) { fp.status = ST_OK; fp.reason = 'none_marked'; return; }
            if (t == Schema.DisplayType.MULTIPICKLIST) {
                proposePicklist(fp, String.join(checkedValues, ';'), active, true);
            } else if (checkedValues.size() > 1) {
                flag(fp, 'conflict', fp.raw);
            } else if (t == Schema.DisplayType.PICKLIST) {
                proposePicklist(fp, checkedValues[0], active, false);
            } else {
                proposeTyped(fp, checkedValues[0], t, d);
            }
            return;
        }

        ReadItem r = read.get(first.Item_Key__c);
        if (r == null) { flag(fp, 'not_found', null); return; }
        fp.raw = r.raw;
        if (r.status != 'ok') { flag(fp, r.status, r.raw); return; }

        String value = r.value;
        if (first.Item_Type__c == 'Checkbox') {
            if (value == 'checked') {
                value = String.isNotBlank(first.Checked_Value__c) ? first.Checked_Value__c : 'true';
            } else if (value == 'unchecked') {
                if (String.isBlank(first.Unchecked_Value__c)) { fp.status = ST_OK; fp.reason = 'none_marked'; return; }
                value = first.Unchecked_Value__c;
            } else {
                flag(fp, 'uncertain', r.raw);
                return;
            }
        }
        if (String.isBlank(value)) { fp.status = ST_OK; fp.reason = 'blank_on_form'; return; }

        if (t == Schema.DisplayType.PICKLIST || t == Schema.DisplayType.MULTIPICKLIST) {
            proposePicklist(fp, value, active, t == Schema.DisplayType.MULTIPICKLIST);
        } else {
            proposeTyped(fp, value, t, d);
        }
    }

    private static void proposePicklist(FieldProposal fp, String value, Set<String> active, Boolean multi) {
        List<String> parts = multi ? value.split(';') : new List<String>{ value };
        List<String> ok = new List<String>();
        for (String part : parts) {
            String match = null;
            for (String a : active) {
                if (a.equalsIgnoreCase(part.trim())) { match = a; }
            }
            if (match == null) { flag(fp, 'out_of_list', value); return; }
            ok.add(match);
        }
        fp.status = ST_OK;
        fp.proposedValue = String.join(ok, ';');
    }

    private static void proposeTyped(FieldProposal fp, String value, Schema.DisplayType t, Schema.DescribeFieldResult d) {
        try {
            if (t == Schema.DisplayType.BOOLEAN) {
                String v = value.toLowerCase();
                if (v != 'true' && v != 'false') { flag(fp, 'invalid_value', value); return; }
                fp.proposedValue = v;
            } else if (t == Schema.DisplayType.DATE) {
                fp.proposedValue = String.valueOf(Date.valueOf(value));
            } else if (t == Schema.DisplayType.DOUBLE || t == Schema.DisplayType.CURRENCY || t == Schema.DisplayType.PERCENT || t == Schema.DisplayType.INTEGER) {
                fp.proposedValue = String.valueOf(Decimal.valueOf(value.replace('%', '').replace(',', '.').trim()));
            } else {
                Integer max = d.getLength();
                if (max != null && max > 0 && value.length() > max) {
                    value = value.left(max);
                    fp.reason = 'truncated';
                }
                fp.proposedValue = value;
            }
            fp.status = ST_OK;
        } catch (Exception e) {
            flag(fp, 'invalid_value', value);
        }
    }

    private static void flag(FieldProposal fp, String reason, String raw) {
        fp.status = ST_FLAG;
        fp.reason = reason;
        fp.proposedValue = null;
        if (raw != null) { fp.raw = raw; }
    }

    public static String checkIdentifiers(Form_Template__mdt tmpl, Map<String, String> readIds, SObject record) {
        List<String> problems = new List<String>();
        compareIdentifier(tmpl.Identifier_Label_On_Form__c, readIds.get('primary'), valueAtPath(record, tmpl.Identifier_Field__c), problems);
        compareIdentifier(tmpl.Secondary_Identifier_Label__c, readIds.get('secondary'), valueAtPath(record, tmpl.Secondary_Identifier_Field__c), problems);
        return problems.isEmpty() ? null : String.join(problems, ' | ');
    }

    private static void compareIdentifier(String label, String readValue, String recordValue, List<String> problems) {
        if (String.isBlank(label) || String.isBlank(readValue) || String.isBlank(recordValue)) {
            return;
        }
        String a = simplify(readValue), b = simplify(recordValue);
        if (a == b || b.contains(a) || a.contains(b)) {
            return;
        }
        // names: accept if every token read on the form exists in the record value
        Set<String> recTokens = new Set<String>(b.split(' '));
        Boolean allFound = true;
        for (String tok : a.split(' ')) {
            if (tok.length() > 2 && !recTokens.contains(tok)) { allFound = false; }
        }
        if (!allFound) {
            problems.add(label + ' na ficha: "' + readValue + '" ≠ registo: "' + recordValue + '"');
        }
    }

    public static String valueAtPath(SObject record, String path) {
        if (record == null || String.isBlank(path)) {
            return null;
        }
        try {
            SObject cur = record;
            List<String> parts = path.split('\\.');
            for (Integer i = 0; i < parts.size() - 1; i++) {
                cur = cur.getSObject(parts[i]);
                if (cur == null) { return null; }
            }
            Object v = cur.get(parts[parts.size() - 1]);
            return v == null ? null : String.valueOf(v);
        } catch (Exception e) {
            return null;
        }
    }

    private static String simplify(String s) {
        String x = s.toLowerCase().trim();
        Map<String, String> acc = new Map<String, String>{ 'á'=>'a','à'=>'a','ã'=>'a','â'=>'a','é'=>'e','ê'=>'e','í'=>'i','ó'=>'o','õ'=>'o','ô'=>'o','ú'=>'u','ç'=>'c' };
        for (String k : acc.keySet()) { x = x.replace(k, acc.get(k)); }
        return x.replaceAll('[^a-z0-9 ]', ' ').replaceAll('\\s+', ' ').trim();
    }

    private static String normalizeForCompare(String v, String type) {
        if (v == null) { return ''; }
        if (type == 'DOUBLE' || type == 'CURRENCY' || type == 'PERCENT' || type == 'INTEGER') {
            try { return String.valueOf(Decimal.valueOf(v).stripTrailingZeros()); } catch (Exception e) { return v; }
        }
        if (type == 'MULTIPICKLIST') {
            List<String> parts = v.split(';'); parts.sort(); return String.join(parts, ';');
        }
        return v.trim().toLowerCase();
    }

    public static Map<String, Object> parse(String text) {
        if (String.isBlank(text)) {
            throw new FormCaptureService.FormCaptureException('Resposta vazia do modelo.');
        }
        String t = text.trim();
        Integer s = t.indexOf('{'), e = t.lastIndexOf('}');
        if (s < 0 || e <= s) {
            throw new FormCaptureService.FormCaptureException('A resposta do modelo não é JSON.');
        }
        return (Map<String, Object>) JSON.deserializeUntyped(t.substring(s, e + 1));
    }
}
