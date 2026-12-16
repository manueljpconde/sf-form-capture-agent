#!/usr/bin/env python3
"""
Gera uma versão do Form Capture Agent com um prefixo nos nomes técnicos (ex.: "acme_") e etiquetas
próprias (ex.: noutra língua, ou bilingues), para orgs com regras de nomenclatura do projeto.

O repositório open source fica genérico; a versão é gerada de novo sempre que o motor muda.

Uso (acrescente --without-agent para uma org sem Agentforce, em que a leitura se faz pelo componente):
  python3 scripts/build-variant.py --prefix acme_ --labels variants/example/labels.json \
      --config config/examples/contact-intake --out ../build/acme

Regras:
  - Objetos, campos, tipos de Custom Metadata, classes Apex, componente LWC, custom permission,
    permission sets, Prompt Template, agente e relatório recebem o prefixo.
  - Nos registos de Custom Metadata da configuração, só os nomes dos campos (<field>) e o nome do
    tipo mudam; os valores (por ex. os campos do objeto de destino) ficam intactos.
  - As etiquetas vêm do ficheiro JSON; o script falha se alguma etiqueta de campo passar de 40 caracteres.
"""
import argparse, json, os, re, shutil, sys

p = argparse.ArgumentParser()
p.add_argument('--prefix', required=True)
p.add_argument('--labels', required=True)
p.add_argument('--config', action='append', default=[])
p.add_argument('--out', required=True)
p.add_argument('--without-agent', action='store_true',
               help='deixa o agente de fora e retira o acesso ao agente dos permission sets (orgs sem Agentforce: a leitura faz-se pelo componente)')
a = p.parse_args()
P = a.prefix
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORE = os.path.join(ROOT, 'force-app/core/main/default')
OUT = os.path.abspath(a.out)
labels = json.load(open(a.labels, encoding='utf-8'))

# ---------- rename map (built from the source tree, so new fields/classes are picked up automatically)
objects = ['Form_Capture__c', 'Form_Template__mdt', 'Form_Field_Map__mdt']
fields = set()
for o in objects:
    d = os.path.join(CORE, 'objects', o, 'fields')
    fields |= {f.replace('.field-meta.xml', '') for f in os.listdir(d)}
classes = sorted(f[:-4] for f in os.listdir(os.path.join(CORE, 'classes')) if f.endswith('.cls'))
general = {o: P + o for o in objects}
general.update({c: P + c for c in classes})
general.update({
    'Form_Template__r': P + 'Form_Template__r',
    'Form_Capture_Use': P + 'Form_Capture_Use',
    'FormCapture_User': P + 'Form_Capture_User',
    'FormCapture_Admin': P + 'Form_Capture_Admin',
    'formCaptureReview': P + 'formCaptureReview',
    'Form_Extract': P + 'Form_Extract',
    'Form_Fill_Agent': P + 'Form_Fill_Agent',
    'Form_Capture_Reports': P + 'Form_Capture_Reports',
    'Form_Capture_Monthly': P + 'Form_Capture_Monthly',
    # relationship names must also carry the prefix (they live on standard objects such as User)
    'Form_Captures_Confirmed': P + 'Form_Captures_Confirmed',
    'Form_Field_Maps': P + 'Form_Field_Maps',
})
field_map = {f: P + f for f in fields}
B = r'(?<![A-Za-z0-9_])'
E = r'(?![A-Za-z0-9_])'

def sub_tokens(text, mapping):
    for k in sorted(mapping, key=len, reverse=True):
        text = re.sub(B + re.escape(k) + E, mapping[k], text)
    return text

def rename_path(rel):
    parts = rel.split(os.sep)
    out = []
    for part in parts:
        for suffix in ['.cls-meta.xml', '.cls', '.field-meta.xml', '.object-meta.xml', '.permissionset-meta.xml',
                       '.customPermission-meta.xml', '.genAiPromptTemplate-meta.xml', '.report-meta.xml',
                       '.reportFolder-meta.xml', '.bundle-meta.xml', '.agent', '.js-meta.xml', '.js', '.html', '.css',
                       '.test.js', '.md-meta.xml', '']:
            if part.endswith(suffix):
                stem = part[:len(part) - len(suffix)] if suffix else part
                break
        if stem in general or stem in field_map:
            stem = general.get(stem) or field_map.get(stem)
        elif stem.startswith('Form_Template.') or stem.startswith('Form_Field_Map.'):
            stem = P + stem
        out.append(stem + suffix)
    return os.sep.join(out)

def copy_tree(src_root, dst_root, is_config=False):
    for d, _, fs in os.walk(src_root):
        for f in fs:
            src = os.path.join(d, f)
            rel = os.path.relpath(src, src_root)
            dst = os.path.join(dst_root, rename_path(rel))
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            text = open(src, encoding='utf-8').read()
            if is_config and f.endswith('.md-meta.xml'):
                text = re.sub(r'<field>([^<]+)</field>', lambda m: '<field>' + field_map.get(m.group(1), m.group(1)) + '</field>', text)
                text = sub_tokens(text, {'Form_Extract': P + 'Form_Extract'})
            else:
                text = sub_tokens(text, {**general, **field_map})
            open(dst, 'w', encoding='utf-8').write(text)

if os.path.exists(OUT):
    shutil.rmtree(OUT)
copy_tree(os.path.join(ROOT, 'force-app'), os.path.join(OUT, 'force-app'))
if a.without_agent:
    shutil.rmtree(os.path.join(OUT, 'force-app', 'agent'), ignore_errors=True)
    psdir = os.path.join(OUT, 'force-app/core/main/default/permissionsets')
    for f in os.listdir(psdir):
        fp = os.path.join(psdir, f)
        t = open(fp, encoding='utf-8').read()
        open(fp, 'w', encoding='utf-8').write(re.sub(r'\s*<agentAccesses>.*?</agentAccesses>', '', t, flags=re.S))
for extra in ['.forceignore', 'LICENSE']:
    if os.path.exists(os.path.join(ROOT, extra)):
        shutil.copy(os.path.join(ROOT, extra), os.path.join(OUT, extra))
for c in a.config:
    copy_tree(os.path.join(ROOT, c), os.path.join(OUT, c), is_config=True)

# ---------- labels
problems = []
def set_tag(path, tag, value, once=True):
    s = open(path, encoding='utf-8').read()
    new, n = re.subn(rf'<{tag}>.*?</{tag}>', f'<{tag}>{value}</{tag}>', s, count=1 if once else 0, flags=re.S)
    if n == 0:
        problems.append(f'sem <{tag}> em {path}')
    open(path, 'w', encoding='utf-8').write(new)

core_out = os.path.join(OUT, 'force-app/core/main/default')
for obj, spec in labels.get('objects', {}).items():
    base = os.path.join(core_out, 'objects', P + obj)
    om = os.path.join(base, P + obj + '.object-meta.xml')
    s = open(om, encoding='utf-8').read()
    s = re.sub(r'(<CustomObject[^>]*>.*?)<label>.*?</label>', lambda m: m.group(1) + f"<label>{spec['label']}</label>", s, count=1, flags=re.S)
    s = re.sub(r'<pluralLabel>.*?</pluralLabel>', f"<pluralLabel>{spec['plural']}</pluralLabel>", s, count=1)
    if 'nameField' in spec:
        s = re.sub(r'(<nameField>.*?)<label>.*?</label>', lambda m: m.group(1) + f"<label>{spec['nameField']}</label>", s, count=1, flags=re.S)
    open(om, 'w', encoding='utf-8').write(s)
    for fld, fspec in spec.get('fields', {}).items():
        fl = fspec if isinstance(fspec, str) else fspec['label']
        if len(fl) > 40:
            problems.append(f'etiqueta > 40 caracteres: {obj}.{fld} "{fl}" ({len(fl)})')
        fp = os.path.join(base, 'fields', P + fld + '.field-meta.xml')
        s = open(fp, encoding='utf-8').read()
        s = re.sub(r'(<fullName>[^<]*</fullName>.*?)<label>.*?</label>', lambda m: m.group(1) + f'<label>{fl}</label>', s, count=1, flags=re.S) \
            if '<fullName>' in s else re.sub(r'<label>.*?</label>', f'<label>{fl}</label>', s, count=1)
        if isinstance(fspec, dict):
            for val, vlab in fspec.get('values', {}).items():
                s = re.sub(rf'(<fullName>{re.escape(val)}</fullName>\s*<default>[^<]*</default>\s*)<label>.*?</label>', lambda m: m.group(1) + f'<label>{vlab}</label>', s)
        open(fp, 'w', encoding='utf-8').write(s)
for name, lab in labels.get('permissionSets', {}).items():
    set_tag(os.path.join(core_out, 'permissionsets', P + name + '.permissionset-meta.xml'), 'label', lab)
for name, lab in labels.get('customPermissions', {}).items():
    set_tag(os.path.join(core_out, 'customPermissions', P + name + '.customPermission-meta.xml'), 'label', lab)
for name, lab in labels.get('lwc', {}).items():
    set_tag(os.path.join(core_out, 'lwc', P + name, P + name + '.js-meta.xml'), 'masterLabel', lab)
for name, lab in labels.get('promptTemplates', {}).items():
    set_tag(os.path.join(core_out, 'genAiPromptTemplates', P + name + '.genAiPromptTemplate-meta.xml'), 'masterLabel', lab)
for name, lab in labels.get('reportFolders', {}).items():
    set_tag(os.path.join(core_out, 'reports', P + name + '.reportFolder-meta.xml'), 'name', lab)
for name, lab in labels.get('reports', {}).items():
    for d, _, fs in os.walk(os.path.join(core_out, 'reports')):
        for f in fs:
            if f == P + name + '.report-meta.xml':
                set_tag(os.path.join(d, f), 'name', lab)
for name, lab in ({} if a.without_agent else labels.get('agents', {})).items():
    ap = os.path.join(OUT, 'force-app/agent/main/default/aiAuthoringBundles', P + name, P + name + '.agent')
    s = open(ap, encoding='utf-8').read()
    s = re.sub(r'agent_label: ".*?"', f'agent_label: "{lab}"', s, count=1)
    open(ap, 'w', encoding='utf-8').write(s)

# ---------- sanity: no un-prefixed names left behind
left = []
for d, _, fs in os.walk(OUT):
    for f in fs:
        t = open(os.path.join(d, f), encoding='utf-8').read()
        for k in list(general) + sorted(fields):
            if re.search(B + re.escape(k) + E, t) and not (k in fields and '/customMetadata/' in os.path.join(d, f).replace(os.sep, '/')):
                left.append(f'{os.path.relpath(os.path.join(d, f), OUT)}: {k}')
if left:
    problems += ['nome sem prefixo: ' + x for x in left[:20]]
if problems:
    print('\n'.join(problems)); sys.exit(1)
print(f'Versão gerada em {OUT} com o prefixo "{P}" ({len(classes)} classes, {len(fields)} campos).')
