# Configurar uma ficha para um objeto

A configuração é feita só com **Custom Metadata**, sem alterar código. Veja o exemplo completo em `config/examples/contact-intake`.

## 1. Form Template (`Form_Template__mdt`) – um por tipo e versão de ficha
| Campo | Exemplo | Notas |
|---|---|---|
| Object API Name | `Contact` | Objeto de destino |
| Version Label | Ficha de inscrição 2024 | |
| Active | ✓ | Usa-se o primeiro template ativo do objeto |
| Identifier Field / Label On Form | `Name` / Nome completo | Para o aviso de registo errado (aceita caminhos com relação, ex.: `Account.Name`) |
| Secondary Identifier Field / Label | `Account.Name` / Entidade | Opcional |
| Extraction Instructions | "As marcas ✓/X aparecem antes do texto da opção…" | Enviado ao modelo |
| Prompt Template | `Form_Extract` | Pode apontar para um template seu, com outro modelo |
| Data Classification | Normal / Categoria especial | |
| Legal Basis and DPIA Confirmed | ✓ | Obrigatório em categoria especial |
| Photo Owner Username | `arquivo@org.pt` | Opcional: na confirmação, as fotos passam para este utilizador ativo, para que quem as carregou não mantenha acesso se sair da equipa. O resultado fica em `Form_Capture__c.Photo_Owner_Transfer__c` |

## 2. Form Field Map (`Form_Field_Map__mdt`) – um por item da ficha
| Item Type | Quando usar | Campos relevantes |
|---|---|---|
| Checkbox | Uma caixa isolada (ex.: "Não enviar email □") | Checked Value / Unchecked Value. Unchecked vazio = não propor nada |
| Option | Uma opção de uma linha com várias opções (uma caixa por opção) | Option Value = valor a gravar. Vazio = "fora da lista" |
| Text / Number / Date | Texto manuscrito | |
| Manual_Review | O campo existe no objeto mas não na ficha | Fica sempre vazio e assinalado |

- **Field API Name vazio** = item informativo: é lido e mostrado, mas nunca gravado.
- Vários itens para o **mesmo campo de texto** são juntos num só texto (ex.: várias opções + observações), separados por ";".
- **Requires Verification** marca itens pouco fiáveis (ex.: opções em texto corrido partidas entre linhas): o valor é proposto, mas com a etiqueta "verificar".
- **Section** e **Hint** ajudam o modelo a localizar o item na ficha.

### Boas práticas (resultado do teste de leitura)
- Use **uma caixa por opção** (Item Type = Option) em vez de pedir ao modelo para escolher a opção: neste teste a precisão subiu de cerca de 81% para 97%.
- Descreva em *Extraction Instructions* a convenção de marcação da ficha.
- Os campos com escalas que não existem na ficha (ex.: uma classificação que só o técnico pode dar) devem ficar como **Manual_Review**.

## 3. Página de registo
Adicione o componente **Revisão de Ficha** à página de registo do objeto (Lightning App Builder), defina a regra de visibilidade **Custom Permission → Form_Capture_Use = true** e ative a página. Quem não tiver a permissão vê a página sem o componente.

> As fotos ficam anexadas ao registo e são visíveis para quem pode **ler** esse registo. Se isso não for aceitável, reveja a partilha do objeto antes de ativar o agente.
