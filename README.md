# Form Capture – Preencher registos a partir de fichas em papel

Componente Salesforce que lê, com IA, as fotos (ou o PDF) de uma ficha em papel preenchida à mão e **propõe** valores para um registo já existente. Um humano revê sempre a proposta, com a ficha ao lado, e só depois se grava. Inclui um agente **Agentforce** (Agent Script) **opcional**, que faz a mesma leitura a partir do painel Agentforce (ver *Limitações conhecidas*).

> Objetivo: nenhum formulário fica só no papel, nem as fichas novas preenchidas fora do escritório nem o arquivo histórico.

## Como funciona

```
Página do registo
 └─ Componente "Revisão de Ficha" (LWC)
      ├─ Carregar fotos (uma por página) ou PDF
      │    └─ fotos ordenadas (a ordem pode ser corrigida) e juntas num só PDF no navegador
      │       → anexado ao registo (prova da origem)
      ├─ Botão "Juntar páginas e ler ficha" / "Ler ficha"   (painel de progresso visível)
      │    ├─ Esquema da ficha (Custom Metadata), filtrado pelos campos que o utilizador pode editar
      │    ├─ Prompt Template multimodal Form_Extract
      │    ├─ Validação: tipos, picklists, "nunca inferir", identificador vs. registo
      │    └─ Form_Capture__c (proposta + auditoria). Nada é gravado no registo.
      ├─ Proposta: ficha | campo | valor atual | valor proposto | estado | aplicar
      └─ Confirmar → grava com as permissões do utilizador e regista quem e quando
           └─ mostra a ficha gravada (link para o PDF), a barra de progresso da equipa
              ("N de M registos com ficha gravada") e uma pequena celebração

Opcional: painel Agentforce → agente "Preencher a partir de Ficha" → mesma leitura (ação ProposeFromFormAction)
```

### Regras garantidas pelo código
- A leitura (pelo componente ou pelo agente opcional) **só propõe**: não grava, não cria e não procura registos.
- As fotos são reduzidas (~1600 px, o que o modelo lê) e juntas num PDF **no navegador**; só o PDF é enviado e fica anexado ao registo, visível apenas para utilizadores internos e com o acesso do registo.
- Nada é gravado sem confirmação. Um valor existente só é substituído se o utilizador escolher explicitamente "Aplicar", e vê o valor atual ao lado do proposto.
- Valores ilegíveis ou duvidosos ficam **vazios e assinalados**, nunca inferidos.
- Só são propostos campos que o utilizador pode editar (FLS). As picklists só aceitam valores ativos; os outros ficam assinalados como "fora da lista".
- Aviso de registo errado quando o identificador lido na ficha (n.º de processo, nome…) não corresponde ao registo.
- Toda a leitura e a gravação no registo de destino correm com as permissões e a partilha do utilizador (`USER_MODE`).
- Só quem tem a custom permission **Form Capture – Use** (incluída no permission set *Form Capture – User*) vê o componente (e usa o agente, se instalado); o motor verifica-a antes de ler ou gravar.
- As propostas (`Form_Capture__c`) e o registo de auditoria são **só de leitura** para os utilizadores: o sistema grava-os depois das verificações de segurança. Só quem criou a proposta a pode confirmar ou descartar.
- Opcional: na confirmação, as fotos podem passar para um dono designado (`Photo_Owner_Username__c`), para que quem as carregou não mantenha acesso se sair da equipa.
- Fichas de **categoria especial** (ex.: saúde) não são processadas sem a confirmação da base jurídica e do DPIA (`Legal_Basis_Confirmed__c`).

## Requisitos

**Componente (obrigatório)**
- **Einstein Generative AI** ativo (Setup → Einstein Setup) **antes** de instalar o motor: sem ele, as classes Apex não compilam.
- Licença *Einstein Prompt Templates* para quem lê fichas (permission set standard *Prompt Template User*).
- Um modelo multimodal disponível no Prompt Builder. Por omissão usa-se `sfdc_ai__DefaultBedrockAnthropicClaude45Sonnet`, que pode ser alterado no template.
- Salesforce CLI (`sf`), autenticada na org de destino, para instalar a partir da fonte.
- Consumo: cada ficha lida consome 1 geração do Prompt Template.

**Agente (opcional)**
- **Agentforce** ativo (Setup → Agentforce Agents) e o tipo de metadados `AiAuthoringBundle` disponível na org (Agent Script).
- Consumo adicional: cada pedido ao agente consome também 1 execução de ação.

> A qualidade de leitura **não é garantida** e depende da letra, da ficha e das fotos. Antes de usar com dados reais, faça o seu próprio teste de leitura (ver `docs/teste-de-leitura.md`).

## Instalação

### Opção A – Unlocked Package (quando houver versão publicada)
1. Ligue o Einstein Generative AI.
2. Instale o pacote pelo link indicado nas *Releases* do repositório.
3. Ative o Prompt Template: `bash scripts/activate-prompt-template.sh <alias-da-org>`.
4. Configure a ficha para o seu objeto (`docs/configurar-objeto.md`) e ponha o componente **Revisão de Ficha** na página de registo.
5. Opcional: publique e ative o agente (`bash scripts/install-agent.sh <alias-da-org>`).

### Opção B – A partir da fonte
1. Ligue o Einstein Generative AI (e o Agentforce, se for usar o agente).
2. Clone o repositório e autentique a Salesforce CLI na org de destino, com o alias que quiser.
3. Corra `bash scripts/install.sh <alias-da-org>` (instala o motor, ativa o Prompt Template e publica o agente).
4. Configure a ficha (`docs/configurar-objeto.md`) e ponha o componente **Revisão de Ficha** na página de registo do objeto (Lightning App Builder).

> **Só o componente, sem agente:** os permission sets do motor incluem o acesso ao agente (`agentAccesses`), e a instalação falha numa org onde o agente não existe. Retire esse bloco dos dois permission sets antes de instalar, ou gere uma versão com `--without-agent` (ver *Versão com prefixo*). Uma opção de instalação sem agente está prevista.

> Se a publicação do agente pela linha de comandos falhar, o script guarda o bundle na org e explica como concluir no **Agentforce Studio** (Commit Version → Activate).

### Criar uma versão do Unlocked Package (para quem mantém o projeto)
É preciso uma org Dev Hub. O pacote **não tem namespace**, por isso as ações do agente apontam para `apex://ProposeFromFormAction`. Só `force-app/core` entra no pacote; o agente e os exemplos instalam-se a partir da fonte.

### Versão com prefixo e etiquetas próprias
Algumas orgs exigem um prefixo em todos os componentes do projeto (por ex. `acme_Form_Capture__c`) ou etiquetas noutra língua. O script `scripts/build-variant.py` gera essa versão a partir da fonte, sem alterar o repositório:

```
python3 scripts/build-variant.py --prefix acme_ --labels variants/example/labels.json \
    --config config/examples/contact-intake --out ../build/acme
```

- Recebem o prefixo os objetos, campos, tipos de Custom Metadata, classes Apex, o componente LWC, a custom permission, os permission sets, o Prompt Template, o agente e o relatório.
- Na configuração da ficha (`--config`, pode repetir-se), só mudam os nomes dos campos dos registos de Custom Metadata. Os valores, como os campos do objeto de destino, ficam iguais.
- As etiquetas vêm do ficheiro JSON. Copie `variants/example/labels.json` e traduza-o.
- O script falha se uma etiqueta de campo tiver mais de 40 caracteres ou se ficar algum nome sem prefixo.
- `--without-agent` gera uma versão sem o agente e sem acesso ao agente nos permission sets, para orgs onde só se liga o Einstein Generative AI e a leitura se faz pelo componente.
- Gere a versão de novo sempre que o motor mudar, e instale-a a partir da pasta de saída.

## Estrutura

| Pasta | Conteúdo |
|---|---|
| `force-app/core` | Motor empacotável: Apex, LWC, Prompt Template, `Form_Capture__c`, Custom Metadata (tipos), permission sets |
| `force-app/agent` | Agente Agent Script `Form_Fill_Agent`, opcional (instalado a partir da fonte em cada org) |
| `config/examples/contact-intake` | Exemplo genérico: ficha de inscrição em papel para o objeto Contacto (todos os tipos de item) |
| `config/settings` | Configuração que liga o Einstein Generative AI (opcional) |
| `variants/example` | Exemplo de etiquetas para gerar uma versão com prefixo (ver abaixo) |
| `scripts` | Instalação, ativação e geração de versões com prefixo |
| `docs` | Configuração, proteção de dados e teste de leitura |

## Permission sets
- **Form Capture – User**: quem preenche registos a partir de fichas (componente de revisão, custom permission *Form Capture – Use* e, se instalado, o agente). Junte o permission set standard *Prompt Template User*. O acesso ao objeto de destino vem das permissões próprias do utilizador. De preferência, inclua-o no grupo de permissões (PSG) da equipa.
- **Form Capture – Admin**: só leitura de todas as propostas e da resposta bruta do modelo, para auditoria. Atribuir só a administradores nomeados.

Na página de registo, defina no componente **Revisão de Ficha** a regra de visibilidade `{!$Permission.CustomPermission.Form_Capture_Use} = true` (já incluída nas páginas de exemplo).

## Medição
`Form_Capture__c` guarda, por ficha: campos propostos, assinalados, corrigidos e gravados, tempo de processamento, início da revisão, e quem confirmou e quando. Com isto pode medir o tempo por ficha, as fichas que entram no Salesforce por mês e a taxa de correção por campo. O componente mostra à equipa o progresso partilhado: quantos registos do objeto já têm ficha gravada (só contagens, contando apenas registos que o utilizador vê).

## Testes e CI
- **Apex** (`FormCaptureTest`): os testes criam um utilizador próprio, com o permission set *Form Capture – User*, e correm como esse utilizador. O resultado não depende das permissões de quem faz a instalação. Os campos que a segurança da org não deixa editar não devem ser propostos, e os testes verificam isso.
- **LWC**: lint (`npm run lint`) e testes Jest (`npm test`) do componente **Revisão de Ficha**.
- **GitHub Actions**: cada pull request corre o lint e os testes LWC. Os testes Apex também correm quando o repositório tem o segredo `SF_AUTH_URL`, que dá acesso a uma org de integração com Agentforce e Einstein Generative AI ativos. Sem esse segredo, esse passo não corre.

## Limitações conhecidas
- **Agente (opcional):** na nossa validação, o agente nem sempre chamou a leitura e não recebeu o registo aberto da página. Use a leitura pelo componente até isso estar resolvido (ver o pedido de funcionalidade da versão com agente). Um pedido repetido do agente já não gera uma segunda leitura.
- **Tamanho:** o PDF enviado pelo componente tem no máximo 2,7 MB (as fotos são comprimidas até caber). PDFs digitalizados maiores usam o carregamento normal, que aparece automaticamente.
- **HEIC:** fotos HEIC só abrem nos navegadores que as suportam; no iPhone, use o formato "Mais compatível" (JPG).

## Licença
Apache-2.0, ver [LICENSE](LICENSE). Fornecido "tal como está", sem garantias.
