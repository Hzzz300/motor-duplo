# Regras do PSScriptAnalyzer para o motor.ps1 (o CI falha em qualquer erro ou aviso fora desta lista).
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        'PSUseApprovedVerbs'           # funcoes com nomes em portugues (Ler-Frota, Gravar-Batimento): escolha de projeto
        'PSUseSingularNouns'           # idem
        'PSAvoidUsingWriteHost'        # painel de terminal: a saida e a tela, nao o pipeline
        'PSAvoidUsingEmptyCatchBlock'  # coleta tolerante: uma sonda que falha (WMI, rede, Drive) nao pode derrubar o painel
        'PSReviewUnusedParameter'      # falso positivo: -Largura/-Altura sao lidos dentro das funcoes (escopo do script)
    )
}
