#!/usr/bin/env bash
# Instalação a partir da fonte (opção B).
# Uso: bash scripts/install.sh <alias-da-org>
# Pré-requisitos: Agentforce e IA generativa ativos (ver README), Salesforce CLI.
set -euo pipefail
ORG="${1:?Indique o alias da org}"
echo "1/5 Motor (objetos, Apex, LWC, permission sets, Prompt Template)"
sf project deploy start --source-dir force-app/core -o "$ORG" --wait 20
echo "2/5 Ativar o Prompt Template"
bash scripts/activate-prompt-template.sh "$ORG"
echo "3/5 Atribuir o permission set de administração ao utilizador atual"
sf org assign permset --name FormCapture_Admin -o "$ORG" || true
echo "4/5 Agente"
bash scripts/install-agent.sh "$ORG"
echo "5/5 Concluído. Falta configurar a ficha para o seu objeto (docs/configurar-objeto.md)."
