# Proteção de dados

Este componente envia imagens de fichas, que podem conter dados pessoais, a um modelo de linguagem através do **Einstein Trust Layer**. Antes de usar com dados reais:

1. **Classifique a ficha** (`Data_Classification__c`). Dados de saúde, de origem racial ou étnica, ou outros do art. 9.º do RGPD são **categoria especial**.
2. Para categoria especial, documente a **base jurídica** e faça o **DPIA**. Só depois marque `Legal_Basis_Confirmed__c`; até lá o motor recusa processar a ficha.
3. Confirme no Setup do Einstein Trust Layer:
   - **retenção zero** de dados no fornecedor do modelo;
   - a **região** de processamento e o fornecedor do modelo escolhido no Prompt Template;
   - o **audit trail** ativo, se quiser auditar prompts e respostas.
4. Teste sempre numa **sandbox com acesso restrito**, de preferência com fichas sintéticas ou anonimizadas.
5. As fotos ficam anexadas ao registo como prova da origem e seguem a partilha do registo. O papel segue a política de arquivo físico da organização.
6. `Form_Capture__c.Raw_Model_Output__c` contém a transcrição do modelo: só o permission set **Admin** a deve ler. Defina uma política de retenção ou eliminação para propostas antigas.
