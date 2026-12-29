-- Procedure V1: NAGP_FIDELA_EXT_VENDA_AGRUP

CREATE OR REPLACE PROCEDURE NAGP_FIDELA_EXT_VENDA_AGRUP (vsDtaInicial DATE, vsDtaFinal DATE, psTipoAgrup VARCHAR2, psTipoExt VARCHAR2) IS

    v_file UTL_FILE.file_type;
    v_line VARCHAR2(32767);
    v_Cabecalho VARCHAR2(4000);
    v_buffer CLOB;
    v_chunk_size CONSTANT PLS_INTEGER := 32000;
    v_varcsv VARCHAR2(400);
    v_dtini DATE;
    v_dtfim DATE;
    v_dir   VARCHAR2(4000);
    v_name  VARCHAR2(3000);

BEGIN
    -- Trata o agrupamento do arquivo
    FOR t IN (SELECT DISTINCT CASE WHEN psTipoAgrup = 'F' THEN 'Full' 
                                   WHEN psTipoAgrup IN ('D','I') THEN REPLACE(TO_CHAR(X.DTA, 'DD/MM/YYYY'), '/','_') 
                                   WHEN psTipoAgrup = 'S' THEN 'S'||SEMANA||'_'||MES||'_'||ANO
                                   WHEN psTipoAgrup = 'M' THEN MES||'_'||ANO
                                   WHEN psTipoAgrup = 'A' THEN ANO
                               END agrup_arq, MIN(DTA) dtamin, MAX(DTA) dtamax
                FROM DIM_TEMPO X
               WHERE X.DTA BETWEEN vsDtaInicial AND vsDtaFinal
               GROUP BY CASE WHEN psTipoAgrup = 'F' THEN 'Full' 
                                   WHEN psTipoAgrup IN ('D','I') THEN REPLACE(TO_CHAR(X.DTA, 'DD/MM/YYYY'), '/','_') 
                                   WHEN psTipoAgrup = 'S' THEN 'S'||SEMANA||'_'||MES||'_'||ANO
                                   WHEN psTipoAgrup = 'M' THEN MES||'_'||ANO
                                   WHEN psTipoAgrup = 'A' THEN ANO
                               END 
               ORDER BY 2)
    
    LOOP
    
    BEGIN
    -- Recebe as variaveis de Data e Nome do Agrupamento pra inserir no tit do arquivo
      v_dtini  := t.dtamin;
      v_dtfim  := t.dtamax;
      v_varcsv := t.agrup_arq;
      
      IF psTipoAgrup = 'I' THEN
         v_varcsv := 'Incremental';
         v_dir    := 'FIDELA';
      ELSE
         v_dir := 'FIDELA';
      END IF;
    
    /* A tabela abaixo irá agrupar os CPFs/CNPJs para serem utilizados na view que gera os arquivos */
    
    DELETE FROM NAGT_TMP_FIDELA WHERE 1=1;
    COMMIT;
      
    INSERT /*+ APPEND */ INTO CONSINCO.NAGT_TMP_FIDELA 
    /* Cupom PDV Remarca */
    SELECT /*+OPTIMIZER_FEATURES_ENABLE('11.2.0.4')*/
           TO_CHAR(Z.CPFCNPJ) CPF, X.SEQNF, X.NROEMPRESA, X.DTAMOVIMENTO, NVL(NAGF_ECOMM_CANALVENDA(X.NROEMPRESA, X.NUMERODF, X.DTAMOVIMENTO,x.nrocheckout), P.PEDIDOID) PEDIDOID
      FROM MFL_DOCTOFISCAL X  INNER JOIN PDV_DOCTO Y ON X.NFECHAVEACESSO = Y.CHAVEACESSO
                                                    AND Y.DTAMOVIMENTO = X.DTAMOVIMENTO
                                                    AND X.NROEMPRESA = Y.NROEMPRESA
                                                    AND X.NUMERODF = Y.NUMERODF
                                                    AND X.SERIEDF = Y.SERIEDF
                              INNER JOIN PDV_DESCONTO Z ON (Z.SEQDOCTO = Y.SEQDOCTO)
                               LEFT JOIN MAD_PEDVENDA P ON P.NROPEDVENDA = X.NROPEDIDOVENDA
                             
    WHERE X.DTAMOVIMENTO BETWEEN v_dtini AND v_dtfim
      AND X.CODGERALOPER IN (37,48,123,610,615,613,810,916,910,911,76)
    
    UNION
    /* Cupom PDV TOTVS */
    SELECT /*+OPTIMIZER_FEATURES_ENABLE('11.2.0.4')*/
           TO_CHAR(XDF.CNPJCPF) CPF, X.SEQNF, X.NROEMPRESA, X.DTAMOVIMENTO, NVL(NAGF_ECOMM_CANALVENDA(X.NROEMPRESA, X.NUMERODF, X.DTAMOVIMENTO,x.nrocheckout), P.PEDIDOID) PEDIDOID 
      FROM MFL_DOCTOFISCAL X  INNER JOIN MFL_DOCTOFIDELIDADE XDF ON XDF.SEQNF = X.SEQNF
                               LEFT JOIN MAD_PEDVENDA P ON P.NROPEDVENDA = X.NROPEDIDOVENDA
                              
    WHERE X.DTAMOVIMENTO BETWEEN v_dtini AND v_dtfim
      AND X.CODGERALOPER IN (37,48,123,610,615,613,810,916,910,911,76)
    
    UNION
    /* Notas sem cupom */
    SELECT TO_CHAR(LPAD(G.NROCGCCPF,9,0)||LPAD(G.DIGCGCCPF,2,0)) CPF, X.SEQNF, X.NROEMPRESA, X.DTAMOVIMENTO, PEDIDOID
      FROM MFL_DOCTOFISCAL X INNER JOIN GE_PESSOA G ON G.SEQPESSOA = X.SEQPESSOA
                             INNER JOIN MAD_PEDVENDA P ON P.NROPEDVENDA = X.NROPEDIDOVENDA AND P.NROEMPRESA = X.NROEMPRESA
      
     WHERE X.DTAMOVIMENTO BETWEEN v_dtini AND v_dtfim
       AND X.CODGERALOPER IN (37,48,123,610,615,613,810,916,910,911,76);
                       
    COMMIT;
        
    END;
        
    -- Primeiro extrai a venda aberta depois agrupada
    -- Abre o arquivo para escrita
    v_file := UTL_FILE.fopen(v_dir, 'Ext_Fidela_VendasAgrup_'||v_varcsv||'.csv', 'w', 32767); 
    v_name := 'Ext_Fidela_VendasAgrup_'||v_varcsv||'.csv';

    -- Pega o nome das colunas para inserir no cabecalho pq tenho preguica
   SELECT LISTAGG(COLUMN_NAME,';') WITHIN GROUP (ORDER BY COLUMN_ID)-- ||';DATA'
      INTO v_Cabecalho
      FROM ALL_TAB_COLUMNS A
     WHERE A.table_name = 'NAGV_FIDELA_VENDAS_AGRUP'
       AND COLUMN_NAME NOT IN ('TXTTIPOVENDA', 'DATA');

    -- Escreve o cabe¿alho do CSV
    UTL_FILE.put_line(v_file, v_Cabecalho);

    -- Executa a query e escreve os resultados

      FOR bs IN (SELECT /*+OPTIMIZER_FEATURES_ENABLE('11.2.0.4')*/
                  A.IDPESSOA,
                  A.IDFILIAL,
                  A.IDCUPOM,
                  A.NROCUPOM,
                  A.DATA_COMPLETA,
                  --A.DATA,
                  A.VALORTOTAL,
                  A.VALORDESC,
                  A.VALORLIQ,
                  A.CANAL,
                  A.QTD_TOT_VENDA FROM NAGV_FIDELA_VENDAS_AGRUP A
                            WHERE a.DATA BETWEEN v_dtini AND v_dtfim
                            )

      LOOP

       v_line := bs.IDPESSOA||';'||
                 bs.IDFILIAL||';'||
                 bs.IDCUPOM||';'||
                 bs.NROCUPOM||';'||
                 bs.DATA_COMPLETA||';'||
                 --bs.DATA||';'||
                 bs.VALORTOTAL||';'||
                 bs.VALORDESC||';'||
                 bs.VALORLIQ||';'||
                 bs.CANAL||';'||
                 bs.QTD_TOT_VENDA;

        v_buffer := v_buffer || v_line || CHR(10); -- Adiciona nova linha ao buffer
        
        IF LENGTH(v_buffer) > v_chunk_size THEN
            UTL_FILE.put_line(v_file, v_buffer); -- Escreve o buffer no arquivo
            v_buffer := ''; -- Limpe o buffer
            
        END IF;
        
    END LOOP;
    
    -- Grava o restante do buffer no final (burro esqueceu)
    IF v_buffer IS NOT NULL THEN
        UTL_FILE.put_line(v_file, v_buffer);
        v_buffer := '';
    END IF;
    
    -- Fecha o arquivo
    UTL_FILE.fclose(v_file);
    
      END LOOP;
      
      COMMIT;

EXCEPTION

    WHEN OTHERS THEN
        IF UTL_FILE.is_open(v_file) THEN
            UTL_FILE.fclose(v_file);
        END IF;
        RAISE;

END;
