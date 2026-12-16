# Form Capture Agent – Preencher registos a partir de fichas em papel

Agente **Agentforce** (Agent Script) que lê fotos de uma ficha em papel preenchida à mão e **propõe** valores para um registo Salesforce já existente. Um humano revê sempre a proposta, com a foto ao lado, e só depois se grava.

> Objetivo: nenhum formulário fica só no papel, nem as fichas novas preenchidas fora do escritório nem o arquivo histórico.

## Como funciona

```
Página do registo
 ├─ Componente "Revisão de Ficha" (LWC)
 │    ├─ Carregar fotos  → ficam anexadas ao registo (prova da origem)
 │    ├─ Proposta: foto | campo | valor atual | valor proposto | estado
 │    └─ Confirmar → grava com as permissões do utilizador e regista quem e quando
 └─ Painel Agentforce → agente "Preencher a partir de Ficha"
      └─ Ação Apex ProposeFromFormAction
           ├─ Esquema da ficha (Custom Metadata), filtrado pelos campos que o utilizador pode editar
           ├─ Prompt Template multimodal Form_Extract (até 3 fotos)
           ├─ Validação: tipos, picklists, "nunca inferir", identificador vs. registo
           └─ Form_Capture__c (proposta + auditoria). Nada é gravado no registo.
```

### Regras garantidas pelo código
- O agente **só lê e propõe**: não grava, não cria e não procura registos.
- Nada é gravado sem confirmação. Um valor existente só é substituído se o utilizador escolher explicitamente "Aplicar", e vê o valor atual ao lado do proposto.
- Valores ilegíveis ou duvidosos ficam **vazios e assinalados**, nunca inferidos.
- Só são propostos campos que o utilizador pode editar (FLS). As picklists só aceitam valores ativos; os outros ficam assinalados como "fora da lista".
- Aviso de registo errado quando o identificador lido na ficha (n.º de processo, nome…) não corresponde ao registo.
- Toda a leitura e a gravação no registo de destino correm com as permissões e a partilha do utilizador (`USER_MODE`).
- Só quem tem a custom permission **Form Capture – Use** (incluída no permission set *Form Capture – User*) vê o componente e usa o agente; o motor verifica-a antes de ler ou gravar.
- As propostas (`Form_Capture__c`) e o registo de auditoria são **só de leitura** para os utilizadores: o sistema grava-os depois das verificações de segurança. Só quem criou a proposta a pode confirmar ou descartar.
- Opcional: na confirmação, as fotos podem passar para um dono designado (`Photo_Owner_Username__c`), para que quem as carregou não mantenha acesso se sair da equipa.
- Fichas de **categoria especial** (ex.: saúde) não são processadas sem a confirmação da base jurídica e do DPIA (`Legal_Basis_Confirmed__c`).

## Requisitos
- Licença Agentforce, com **Einstein Generative AI** e **Agentforce** ativos (Setup → Einstein Setup; Setup → Agentforce Agents).
- O tipo de metadados `AiAuthoringBundle` disponível na org (Agent Script).
- Um modelo multimodal disponível no Prompt Builder. Por omissão usa-se `sfdc_ai__DefaultBedrockAnthropicClaude45Sonnet`, que pode ser alterado no template.
- Salesforce CLI (`sf`), autenticada na org de destino, para instalar a partir da fonte.
- Créditos Agentforce: cada ficha consome 1 execução de ação do agente e 1 geração de prompt.

> A qualidade de leitura **não é garantida** e depende da letra, da ficha e das fotos. Antes de usar com dados reais, faça o seu próprio teste de leitura (ver `docs/teste-de-leitura.md`).

## Instalação

### Opção A – Unlocked Package (quando houver versão publicada)
1. Instale o pacote pelo link indicado nas *Releases* do repositório.
2. Ative o Prompt Template: `bash scripts/activate-prompt-template.sh <alias-da-org>`.
3. Publique e ative o agente: `bash scripts/install-agent.sh <alias-da-org>`.
4. Configure a ficha para o seu objeto (`docs/configurar-objeto.md`).

### Opção B – A partir da fonte
1. Clone o repositório e autentique a Salesforce CLI na org de destino, com o alias que quiser.
2. Corra `bash scripts/install.sh <alias-da-org>`.
3. Configure a ficha (`docs/configurar-objeto.md`) e ponha o componente **Revisão de Ficha** na página de registo do objeto (Lightning App Builder).

> Se a publicação do agente pela linha de comandos falhar, o script guarda o bundle na org e explica como concluir no **Agentforce Studio** (Commit Version → Activate).

### Criar uma versão do Unlocked Package (para quem mantém o projeto)
É preciso uma org Dev Hub. O pacote **não tem namespace**, por isso as ações do agente apontam para `apex://ProposeFromFormAction`. Só `force-app/core` entra no pacote; o agente e os exemplos instalam-se a partir da fonte.

## Estrutura

| Pasta | Conteúdo |
|---|---|
| `force-app/core` | Motor empacotável: Apex, LWC, Prompt Template, `Form_Capture__c`, Custom Metadata (tipos), permission sets |
| `force-app/agent` | Agente Agent Script `Form_Fill_Agent` (instalado a partir da fonte em cada org) |
| `config/examples/contact-intake` | Exemplo genérico: ficha de inscrição em papel para o objeto Contacto (todos os tipos de item) |
| `config/settings` | Configuração que liga o Einstein Generative AI (opcional) |
| `scripts` | Instalação e ativação |
| `docs` | Configuração, proteção de dados e teste de leitura |

## Permission sets
- **Form Capture – User**: quem preenche registos a partir de fichas (agente + ecrã de revisão, custom permission *Form Capture – Use*). O acesso ao objeto de destino vem das permissões próprias do utilizador. De preferência, inclua-o no grupo de permissões (PSG) da equipa.
- **Form Capture – Admin**: só leitura de todas as propostas e da resposta bruta do modelo, para auditoria. Atribuir só a administradores nomeados.

Na página de registo, defina no componente **Revisão de Ficha** a regra de visibilidade `{!$Permission.CustomPermission.Form_Capture_Use} = true` (já incluída nas páginas de exemplo).

## Medição
`Form_Capture__c` guarda, por ficha: campos propostos, assinalados, corrigidos e gravados, tempo de processamento, início da revisão, e quem confirmou e quando. Com isto pode medir o tempo por ficha, as fichas que entram no Salesforce por mês e a taxa de correção por campo.

## Licença
Apache-2.0, ver [LICENSE](LICENSE). Fornecido "tal como está", sem garantias.
