#!/usr/bin/env bash
# Valida, publica e ativa o agente Agent Script "Form_Fill_Agent".
# Uso: bash scripts/install-agent.sh <alias-da-org>
set -uo pipefail
ORG="${1:?Indique o alias da org}"
AGENT="Form_Fill_Agent"
if sf agent validate authoring-bundle --api-name "$AGENT" -o "$ORG" \
   && sf agent publish authoring-bundle --api-name "$AGENT" -o "$ORG"; then
  sf agent activate --api-name "$AGENT" -o "$ORG"
  echo "Agente publicado e ativo."
else
  echo "Não foi possível publicar pela linha de comandos. A guardar o bundle na org..."
  sf project deploy start --source-dir force-app/agent -o "$ORG" --wait 10
  cat <<MSG
O bundle foi guardado. Para concluir:
  1. Abra Agentforce Studio > Agents > "Preencher a partir de Ficha".
  2. Confirme que o painel Problems mostra 0 erros.
  3. Clique em "Commit Version" e depois em "Activate".
MSG
fi
sf org assign permset --name FormCapture_User -o "$ORG" >/dev/null 2>&1 || true
