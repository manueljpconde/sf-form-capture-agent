#!/usr/bin/env bash
# Ativa a versão mais recente do Prompt Template Form_Extract numa org.
# A primeira instalação cria uma versão inativa; este script lê o identificador
# atribuído pela org e marca-o como ativo.
# Uso: bash scripts/activate-prompt-template.sh <alias-da-org> [NomeDoTemplate]
set -euo pipefail
ORG="${1:?Indique o alias da org}"
TPL="${2:-Form_Extract}"
SRC="force-app/core/main/default/genAiPromptTemplates/${TPL}.genAiPromptTemplate-meta.xml"
TMP="$(mktemp -d)"
sf project retrieve start --metadata "GenAiPromptTemplate:${TPL}" -o "$ORG" --target-metadata-dir "$TMP" --unzip >/dev/null
RET="$(find "$TMP" -name "${TPL}.genAiPromptTemplate*" | head -1)"
VID="$(grep -o '<versionIdentifier>[^<]*' "$RET" | sed 's/<versionIdentifier>//' | sort -t_ -k2 -n | tail -1)"
echo "Versão a ativar: $VID"
python3 - "$SRC" "$VID" "$TMP/activate.xml" <<'PY'
import re,sys
src,vid,out=sys.argv[1:]
s=open(src).read()
s=re.sub(r'\s*<activeVersionIdentifier>.*?</activeVersionIdentifier>','',s)
s=re.sub(r'\s*<versionIdentifier>.*?</versionIdentifier>','',s)
s=s.replace('<GenAiPromptTemplate xmlns="http://soap.sforce.com/2006/04/metadata">','<GenAiPromptTemplate xmlns="http://soap.sforce.com/2006/04/metadata">\n    <activeVersionIdentifier>'+vid+'</activeVersionIdentifier>',1)
s=s.replace('<status>Published</status>','<status>Published</status>\n        <versionIdentifier>'+vid+'</versionIdentifier>',1)
open(out,'w').write(s)
PY
mkdir -p "$TMP/pkg/genAiPromptTemplates"
cp "$TMP/activate.xml" "$TMP/pkg/genAiPromptTemplates/${TPL}.genAiPromptTemplate"
cat > "$TMP/pkg/package.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<Package xmlns="http://soap.sforce.com/2006/04/metadata"><types><members>${TPL}</members><name>GenAiPromptTemplate</name></types><version>66.0</version></Package>
XML
sf project deploy start --metadata-dir "$TMP/pkg" -o "$ORG" --wait 10
echo "Prompt Template ${TPL} ativo."
