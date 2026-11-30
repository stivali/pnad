###############################################################################
#
#  PNAD CONTÍNUA - SÉRIES DE HORAS TRABALHADAS
#
#  Autor: Matheus Stivali
#  Versão inicial: 12/05/2026
#  Revisão: 30/11/2026
#
#  Objetivo:
#   Calcular séries trimestrais das médias de horas habituais
#   e efetivas de trabalho por posição na ocupação, com
#   erros-padrão e intervalos de confiança de 95%.
#
#  Entradas:
#   - Microdados trimestrais da PNADC em formato Parquet
#
#  Saídas:
#   - Séries trimestrais em formatos RDS, CSV e XLSX
#   - Gráfico das horas habituais e efetivas de trabalho
#
#  Observações:
#   - Utiliza os pesos replicados bootstrap da PNADC.
#   - Processa individualmente os arquivos trimestrais.
#   - O período depende dos microdados disponíveis.
#   - Executar a partir da raiz do projeto RStudio.
#
###############################################################################

library("PNADcIBGE")
library("survey")
library("tidyverse")
library("arrow")
library("openxlsx")


# Seleciona os ocupados antes da construção do desenho
# amostral para reduzir o consumo de memória e o tempo
# de processamento.
#
# A PNADC utiliza pesos replicados (bootstrap).
# Testes de equivalência confirmaram que, para o
# trimestre analisado, a seleção prévia dos ocupados
# não altera as estimativas pontuais nem os erros-padrão.



###############################################################################
## Configuração
###############################################################################

pnadc_trim_parquet <- "D:/Data/PNADC/Trimestral/parquet"
pnadc_resultados   <- "outputs"

###############################################################################
## Variáveis necessárias para o desenho amostral
###############################################################################

vars_plano_t <- c(
  "Ano", "Trimestre", "UF", "UPA", "Estrato",
  "V1008", "V1014", "V1027", "V1028",
  "V1029", "V1033", "posest", "posest_sxi",
  "V2003", "ID_DOMICILIO",
  sprintf("V1028%03d", 1:200)
)


###############################################################################
## Função para o cálculo das horas trabalhadas
###############################################################################

calcula_horas <- function(arquivo) {
  
  ## Seleciona apenas os ocupados e as variáveis utilizadas
  dados <- arrow::open_dataset(arquivo, 
                               format = "parquet") %>%
    
    filter(VD4002 == 1) %>%
    
    select(all_of(c("VD4009", "VD4031", "VD4035",
                    vars_plano_t))) %>%
    
    collect()
  
  ## Identifica o período de referência
  ano <- as.integer(unique(dados$Ano))
  trimestre <- as.integer(unique(dados$Trimestre))
  
  ## Constrói o desenho amostral
  ##
  ## A seleção prévia dos ocupados reduz o consumo de memória
  ## e o tempo de processamento. Essa abordagem utiliza os
  ## pesos replicados bootstrap fornecidos pelo IBGE.
  ## Testes para 2025 T4 confirmaram a equivalência com a
  ## seleção dos ocupados após a construção do desenho.
  
  desenho <- PNADcIBGE::pnadc_design(dados)
  
  ## Verifica se as variáveis apresentam padrões distintos
  ## de valores ausentes (NA)
  na_distintos <- any(
    is.na(dados$VD4031) != is.na(dados$VD4035)
  )
  
  ## Estimação conjunta das horas habituais e efetivas
  if (!na_distintos) {
    
    resultado <- survey::svyby(
      # Variáveis para as quais serão calculadas as estatísticas
      formula = ~VD4031 + VD4035,
      # variável que define os grupos (posição na ocupação)
      by = ~VD4009,
      design = desenho,
      # função/estatística considerada (média)
      FUN = survey::svymean,
      na.rm = TRUE,
      vartype = c("se", "ci")
    ) %>%
      as_tibble() %>%
      rename(
        VD4031_se   = se1,
        VD4035_se   = se2,
        VD4031_ci_l = ci_l.VD4031,
        VD4031_ci_u = ci_u.VD4031,
        VD4035_ci_l = ci_l.VD4035,
        VD4035_ci_u = ci_u.VD4035
      )
    
  } else {
    
    ## Estimação separada quando os padrões de valores
    ## ausentes não são coincidentes
    
    message("Padrões distintos de NA: ", ano, " T", trimestre,
            ". Estimação separada.")
    
    horas_hab <- survey::svyby(
      ~VD4031,
      ~VD4009,
      design = desenho,
      FUN = survey::svymean,
      na.rm = TRUE,
      vartype = c("se", "ci")
    ) %>%
      as_tibble() %>%
      rename(
        VD4031_se   = se,
        VD4031_ci_l = ci_l,
        VD4031_ci_u = ci_u
      )
    
    horas_efe <- survey::svyby(
      ~VD4035,
      ~VD4009,
      design = desenho,
      FUN = survey::svymean,
      na.rm = TRUE,
      vartype = c("se", "ci")
    ) %>%
      as_tibble() %>%
      rename(
        VD4035_se   = se,
        VD4035_ci_l = ci_l,
        VD4035_ci_u = ci_u
      )
    
    resultado <- left_join(
      horas_efe, horas_hab,
      by = "VD4009"
    )
  }
  
  ## Retorna os resultados na estrutura original
  resultado %>%
    mutate(
      ano = ano,
      trimestre = trimestre
    ) %>%
    select(
      ano, trimestre, VD4009,
      VD4035, VD4035_se, VD4035_ci_l, VD4035_ci_u,
      VD4031, VD4031_se, VD4031_ci_l, VD4031_ci_u
    )
}


arquivo_teste <- file.path(
  pnadc_trim_parquet,
  "PNADC_2025_T4.parquet"
)

# tempo_funcao <- system.time({
#   
#   horas_teste <- calcula_horas(arquivo_teste)
#   
# })
# 
# tempo_funcao


###############################################################################
## Série trimestral
###############################################################################

arquivos_trimestrais <- 
  list.files(pnadc_trim_parquet,
             pattern = "^PNADC_[0-9]{4}_T[1-4]\\.parquet$",
             full.names = TRUE)
  

horas <- purrr::map_dfr(
  sort(arquivos_trimestrais),
  function(arquivo) {
    
    message("Processando: ", basename(arquivo))
    
    resultado <- calcula_horas(arquivo)
    
    gc()
    
    resultado
  }
) %>%
  arrange(ano, trimestre, VD4009)


###############################################################################
## Salvamento dos resultados
###############################################################################

saveRDS(
  horas,
  file.path(pnadc_resultados,
            "horas_trabalhadas_trimestral.rds")
)

write_csv(
  horas,
  file.path(pnadc_resultados,
            "horas_trabalhadas_trimestral.csv")
)

write.xlsx(
  horas,
  file = file.path(pnadc_resultados,
                   "horas_trabalhadas_trimestral.xlsx"),
  overwrite = TRUE
)


###############################################################################
## Gráfico das horas trabalhadas
###############################################################################

pnadc_resultados <-
  readRDS(file.path(pnadc_resultados,
                    "horas_trabalhadas_trimestral.rds"))

rotulos_VD4009 <- c(
  "01" = "Privado com carteira",
  "02" = "Privado sem carteira",
  "03" = "Doméstico com carteira",
  "04" = "Doméstico sem carteira",
  "05" = "Público com carteira",
  "06" = "Público sem carteira",
  "07" = "Militar e estatutário",
  "08" = "Empregador",
  "09" = "Conta-própria",
  "10" = "Trabalhador familiar auxiliar"
)

graf_horas <- horas %>%
  mutate(
    periodo = ano + (trimestre - 1) / 4,
    
    VD4009 = str_pad(
      as.character(VD4009),
      width = 2, pad = "0"
    ),
    
    posicao = factor(
      VD4009,
      levels = names(rotulos_VD4009),
      labels = unname(rotulos_VD4009)
    )
  ) %>%
  select(periodo, posicao, VD4031, VD4035) %>%
  pivot_longer(
    cols = c(VD4031, VD4035),
    names_to = "tipo",
    values_to = "horas"
  ) %>%
  mutate(
    tipo = factor(
      tipo,
      levels = c("VD4031", "VD4035"),
      labels = c("Habituais", "Efetivas")
    )
  )

plot_horas <- ggplot(
  graf_horas,
  aes(x = periodo, y = horas, color = tipo)
) +
  geom_line(linewidth = 0.7) +
  facet_wrap(
    ~posicao,
    ncol = 2
  ) +
  scale_color_manual(
    values = c(
      "Habituais" = "#2166AC",
      "Efetivas"  = "#B2182B"
    )
  ) +
  scale_x_continuous(
    breaks = seq(2012, max(horas$ano), by = 3)
  ) +
  labs(
    title = "Horas trabalhadas por posição na ocupação",
    subtitle = "Brasil — PNAD Contínua trimestral",
    x = NULL,
    y = "Horas semanais",
    color = NULL,
    caption = "Fonte: Elaboração própria a partir dos microdados da PNAD Contínua (IBGE)."
  ) +
  theme_minimal(base_size = 11) +
  theme(
    legend.position = "bottom",
    strip.text = element_text(face = "bold"),
    panel.grid.minor = element_blank(),
    panel.spacing = grid::unit(1, "lines"),
    plot.title = element_text(face = "bold"),
    plot.caption = element_text(hjust = 0)
  )


ggsave(filename = file.path(pnadc_resultados,
                            "horas_trabalhadas_trimestral.png"),
       plot = plot_horas,
       width = 10,
       height = 12)

plot_horas


###############################################################################
## Distribuição das jornadas de trabalho
###############################################################################

ano_ref <- 2025
trimestre_ref <- 4

arquivo_ref <- file.path(
  pnadc_trim_parquet,
  sprintf("PNADC_%d_T%d.parquet", ano_ref, trimestre_ref)
)

pnad_ref <- 
  arrow::open_dataset(arquivo_ref, format = "parquet") %>%
  
  filter(VD4002 == 1) %>%
  
  select(all_of(c("VD4009", "VD4035", vars_plano_t))) %>%
  
  collect() %>%
  
  mutate(ate_40     = as.integer(VD4035 <= 40),
         entre4044  = as.integer(VD4035 > 40 & VD4035 <= 44),
         mais_44    = as.integer(VD4035 > 44)) %>%
    
  PNADcIBGE::pnadc_design()

tab_jornada <- 
  survey::svyby(formula = ~ate_40 + entre4044 + mais_44,
                by = ~VD4009,
                design = pnad_ref,
                FUN = survey::svymean,
                na.rm = TRUE,
                vartype = c("se", "ci")) %>%
  
  as_tibble() %>%
  rename(ate_40_se      = se1,
         entre4044_se   = se2,
         mais_44_se     = se3,
         ate_40_ci_l    = ci_l.ate_40,
         ate_40_ci_u    = ci_u.ate_40,
         entre4044_ci_l = ci_l.entre4044,
         entre4044_ci_u = ci_u.entre4044,
         mais_44_ci_l   = ci_l.mais_44,
         mais_44_ci_u   = ci_u.mais_44) %>%
  
  mutate(ano = ano_ref,
         trimestre = trimestre_ref,
         VD4009 = str_pad(as.character(VD4009),
                          width = 2, pad = "0"),
         posicao = factor(
           VD4009,
           levels = names(rotulos_VD4009),
           labels = unname(rotulos_VD4009))
         ) %>%
  relocate(ano, trimestre, VD4009, posicao)


graf_jornada <- tab_jornada %>%
  mutate(posicao = forcats::fct_reorder(posicao, 
                                        entre4044 + mais_44)) %>%
  select(posicao, ate_40, entre4044, mais_44) %>%
  pivot_longer(
    cols = c(ate_40, entre4044, mais_44),
    names_to = "jornada",
    values_to = "proporcao") %>%
  
  mutate(jornada = factor(
    jornada,
    levels = c("ate_40", "entre4044", "mais_44"),
    labels = c("Até 40 horas",
               "Mais de 40 até 44 horas",
               "Acima de 44 horas")
  )
  )

plot_jornada <- 
  ggplot(graf_jornada,
         aes(x = proporcao, 
             y = posicao, 
             fill = jornada)) +
  
  geom_col(width = 0.7,
           position = position_stack(reverse = TRUE)) +
  
  geom_text(aes(label = if_else(proporcao >= 0.05,
                                scales::percent(proporcao, 
                                                accuracy = 0.1,
                                                decimal.mark = ","),
                                ""),
                color = jornada),
            position = position_stack(vjust = 0.5, 
                                      reverse = TRUE),
            size = 3.5) +
  
  scale_fill_manual(
    values = c(
      "Até 40 horas"            = "#2166AC",
      "Mais de 40 até 44 horas" = "#E6AB42",
      "Acima de 44 horas"       = "#B2182B")
    ) +
  
  scale_color_manual(
    values = c(
      "Até 40 horas"            = "white",
      "Mais de 40 até 44 horas" = "black",
      "Acima de 44 horas"       = "white"
    ),
    guide = "none") +
  
  scale_x_continuous(
    labels = scales::label_percent(),
    breaks = seq(0, 1, by = 0.25),
    expand = expansion(mult = c(0, 0.02))) +
  
  labs(title = "Distribuição das jornadas de trabalho",
       subtitle = paste0(
         "Horas efetivas - Brasil, ",
         trimestre_ref, "º trimestre de ", ano_ref),
       x = "Proporção dos ocupados",
       y = NULL,
       fill = NULL,
       caption = paste("Fonte: Elaboração própria a partir dos",
                       "microdados da PNAD Contínua (IBGE).")) +
  
  theme_minimal(base_size = 11) +
  
  theme(
    legend.position = "bottom",
    panel.grid.minor = element_blank(),
    panel.grid.major.y = element_blank(),
    plot.title = element_text(face = "bold"),
    plot.caption = element_text(hjust = 0)
  )

plot_jornada