# Produtos › Criar Produto com IA

Pedido do usuário em 26/11/2026. Botão grande azul **Criar Produto com IA** na seção Produtos (só administradores). O
produto é cadastrado **no Lunna** (rascunho próprio) e, depois de pronto, exportado para o ERP (etapa seguinte). O modelo
é neutro de ERP: a estrutura de campos foi tirada do cadastro do Olist (que outros ERPs, como Bling e Upseller, seguem
quase igual), mas sem nomes de campo de um ERP específico. A exportação vai em adaptadores (`Erp::Exporters::*`), com o
resultado em `catalog_products.erp_exports`.

Fora desta página (ficam para a publicação do anúncio): promoção/desconto, tipo de anúncio (Clássico/Premium), envio,
Flex, frete grátis e a publicação no Mercado Livre.

## Tipos

- **Simples** (`simple`): um produto, um SKU.
- **Com variações** (`variations`): até 3 **tipos de variação** combinados (ex.: roupas com Cor e Tamanho; Cor,
  Voltagem, Tamanho, Tom ou outro digitado). Os botões dos tipos que faltam continuam visíveis depois do primeiro
  (corrigido em 26/11/2026: antes só sobrava um campo "Outro eixo"). Os valores são digitados separados por vírgula, a
  tela mostra a conta (ex.: 3 × 4 = 12 variações) e "Montar grade" cria todas as combinações (mantendo SKU/EAN/estoque das linhas que já
  existiam). Cada linha: SKU, EAN, preço, estoque inicial (opcional) e **É kit**. Com o preço ou o estoque da 1ª
  linha preenchido, aparece ao lado **Repetir em todas**, que copia o valor para todas as variações (substitui).
- **Kit** (`kit`): composição de produtos já existentes (SKU + quantidade), escolhidos dos produtos do ERP sincronizados no
  Lunna (`GET /api/catalog_products/sku_search`; pai de variações fica de fora). Opção **Não tenho / não quero SKUs de
  referência**: segue com as referências livres. O custo somado dos componentes aparece e pode ser usado como custo.
  Com pelo menos um componente indicado (e sem "Não tenho / não quero SKUs"), aparece abaixo de Links a caixa **Usar como
  referências os produtos que formarão o(s) kit(s), inclusive suas descrições, fichas técnicas e demais especificações**
  (`use_component_references`, 26/11/2026). Marcada, Links e Texto ficam desabilitados (o conteúdo fica guardado) e a
  IA usa só os componentes: cadastro do ERP, atributos do anúncio e a descrição do anúncio de cada componente
  (`Catalog::Evidence#components_only?`). Sem componentes a caixa some e é desmarcada.

### Kit = 1 produto com variações + 1 produto simples (26/11/2026)

No tipo Kit, acima das Referências, o card **Composição do kit** pergunta se o kit é 1 produto com variações + 1 produto
simples (Não/Sim, com exemplo). Com **Sim**:
- duas colunas: **SKU do produto simples** e **SKU pai do produto com variações**, cada um com quantidade (padrão 1). O
  Lunna confere os dois nos produtos do ERP sincronizados (`GET /api/catalog_products/kit_parts`, `Catalog::KitParts`):
  SKU inexistente, simples que é pai de variações ou kit, pai que não tem variações (se for uma variação, diz qual é o pai);
- importa as variações do pai (`parent_olist_id`), com o valor tirado do fim da descrição ("… - 220V" → 220V) e o tipo
  deduzido dos valores (Voltagem, Cor, Tom, Tamanho; senão "Variação", editável);
- mostra a prévia: uma linha por variação = variação + simples, com o custo do kit (custos do ERP) e o **preço
  sugerido** (preço cheio da variação × qtd + preço cheio do simples × qtd); dá para desmarcar variações que não viram
  kit. **Não sugere SKU** (27/11/2026, pedido do usuário): o Lunna poderá ser usado por outras lojas e o padrão de SKU da
  loja piloto não vale para elas; os SKUs ficam em branco (ou pela planilha);
- **Montar kits** grava (`kit_with_variations`, `kit_simple_sku`/`_quantity`, `kit_parent_sku`/`_quantity`) e leva tudo
  para a grade de variações ("2. Kits por variação"): cada linha é kit (`kit: true`, componente = a variação do pai) e o
  simples fica nos itens comuns (`common_components`). SKU, EAN, preço, estoque, "Repetir em todas" e a planilha valem
  como em "Com variações"; a coluna Composição mostra "LS-SCN01-110 + LS-DIF". "Montar de novo" mantém o que já foi
  preenchido nas variações que continuam. Responder "Não" com kits montados pede confirmação e tira a grade.
- A caixa "Usar como referências os produtos que formarão o(s) kit(s)" aparece com o simples e a grade montados; a IA
  recebe a composição de cada kit (`KIT COM VARIAÇÕES` no prompt) e escreve o kit em geral, sem fixar a variação, com o
  atributo da variação só no produto com variações e a embalagem em branco (regras do kit).

### Ajustes de 27/11/2026 no Kit

- **Preço sugerido** = soma do **preço cheio** (preço de venda cadastrado no ERP, não o promocional) dos componentes ×
  quantidade (`compositionPrice`). No kit comum vai para o preço de venda se ele estiver vazio e acompanha a soma
  enquanto for o valor sugerido (ao adicionar o 2º componente ela sobe); depois de editado, não muda mais. No kit com
  variações, cada linha montada recebe o preço da sua composição. Componente sem preço: não sugere e avisa quais faltam.
- **Usar como referências as fotos dos produtos que formarão o(s) kit(s)** (`use_component_photos`): caixa abaixo de
  Fotos, com a mesma regra de exibição da caixa abaixo de Links (só com componentes indicados; sem eles some e é
  desmarcada). Marcada, Anexar fotos e a área de colar ficam desabilitados (as já anexadas ficam guardadas) e a IA recebe
  as fotos dos anúncios dos componentes (até 3 por SKU, 10 no total, alternando entre os componentes;
  `Catalog::Evidence#component_photo_urls`), avisada de que cada foto mostra um componente, não o kit montado.
- As duas caixas ("produtos" e "fotos" dos componentes) têm destaque maior: faixa azul clara, borda, texto em negrito.
- Exemplos da tela sem SKUs da loja piloto (antes "LS-DIF", "LS-SCN01").

### Variação que é kit (decisão de 26/11/2026)

No Olist há 26 variações que são kits (`olist_products.kind = "K"` com `variation_kind = "V"`), sempre no formato
**item que varia + item fixo**: Base Glow 104/105/109… + Pó Solto em todas (`LS-KIT-BASE-POSOLTO`); Secador SCN-01
127V/220V + Difusor (`LS-SCN01-DIF`). Para não existir um 4º tipo nem repetir o item fixo em cada linha:
- cada linha da grade tem **É kit**; marcada, abre a escolha do **item próprio** daquela variação;
- **Itens em todas as variações-kit** (`common_components`) guarda o item fixo uma vez só;
- a composição de uma variação é comuns + próprios (`CatalogProduct#components_for`); linha sem "É kit" é item único.

## Regras de criação (base: regras das fichas de anúncio do usuário, adaptadas)

Quem preenche o quê:
- **Usuário:** referências (links, texto, fotos), SKU/EAN/preço/estoque das variações, preço, custo, medidas da
  embalagem, garantia, regulatório (Anvisa), observações.
- **IA:** nome, marca, linha, modelo, categoria (caminho completo), condição, formato de venda, títulos, descrição, ficha
  técnica, palavras-chave/SEO, medidas da embalagem só quando estão nas referências e são do próprio produto, e sugestão
  de eixos/valores de variação quando o usuário ainda não criou nenhuma.
- A IA **nunca troca o que já tem valor**: por padrão só preenche o que está vazio; a alternativa dela fica em
  `ai_suggestions.kept` ("Sugestões da IA não aplicadas", com "usar esta"). "Gerar de novo substituindo os textos"
  (`replace: true`) troca os textos da IA, nunca preço, SKU, EAN, estoque ou medidas digitadas.
- **Fiscal** (NCM, CEST, origem ICMS, tipo SPED): a IA só sugere (`ai_suggestions.fiscal`), destacado na aba Fiscal com
  "usar"; o usuário confirma.

Método no prompt (`Catalog::AiDraft`): evidências → diagnóstico → texto → verificação.
- Só entra o que está nas evidências; inferido, incerto ou contraditório vai para **Para conferir** (`ai_review`).
  Nada de deduzir voltagem/material/potência/certificação pela foto, nem "profissional/original/premium" sem suporte,
  marcas de concorrentes, depoimentos.
- Títulos: 4, distintos (o ML inativa duplicados), até 60 caracteres; os maiores são descartados e avisados.
- Descrição: texto simples, sem links/contatos/emojis/HTML (limpos também no servidor), seções em MAIÚSCULAS
  (apresentação, diferenciais, modo de uso, conteúdo da embalagem, especificações, precauções, composição).
- Kit: atributo de um componente fica com ele (a cor do acessório não é a do produto principal). A embalagem do kit
  nunca vem de um componente (26/11/2026: a IA usou a caixa do difusor como a do kit secador + difusor): fica em branco,
  com aviso, para o usuário informar.
- EAN: dígito verificador validado (API e tela) e diferente entre variações; SKU diferente entre variações; o kit não
  pode conter o próprio SKU.

Evidências (`Catalog::Evidence`): texto e observações do usuário; links (anúncio do ML lido pela API: título,
atributos, descrição; outros sites pelo texto da página, até 12 mil caracteres, só endereços públicos); SKUs de
referência (cadastro do ERP + anúncio do ML do mesmo SKU, com os atributos com valor lidos na hora); fotos anexadas (até 6,
vão para o modelo de visão).

### Ajustes de 26/11/2026 (pedido do usuário)

- **Custo** é opcional, com o aviso "O custo será atualizado pelo valor de custo informado no lançamento do seu
  estoque, pelo método PEPS (Primeiro que entra, primeira que sai)".
- Abaixo do texto das Referências: sugestão de colar ficha técnica, descrição, perguntas e respostas e avaliações dos
  anúncios usados como referência.
- Fotos de referência também por **colar (Ctrl+V)** um print ou imagem copiada (área "Clique aqui e cole"), além do
  upload de arquivo.
- **Planilha das variações**: "Baixar modelo de planilha" gera um CSV (`;`, UTF-8 com BOM, abre em colunas no Excel)
  com uma coluna por eixo e as variações da grade já preenchidas (se a grade estiver vazia, é montada com os valores
  digitados), mais SKU, EAN, Preço e Estoque inicial. "Enviar planilha preenchida" lê o CSV (`;` ou `,`, com aspas),
  casa as linhas pelos valores dos eixos (sem diferenciar maiúsculas/acentos), preenche SKU/EAN/preço/estoque, cria a
  variação quando a combinação é nova e aponta EAN inválido e colunas faltando (`importVariationsSheet`). Preço aceita
  "129,90" e "1.299,90".

## Status

`rascunho` → `em_revisao` (depois do rascunho da IA) → `pronto` ("Marcar como pronto", bloqueado com EAN inválido ou
título acima de 60). Estoque inicial é opcional; sem ele, o estoque entra depois pela seção Estoque.

## Próximas etapas

1. Imagens: galeria por variação com o gerador de fotos que já existe (aprovar/reprovar, ordem, custo em R$, "+ Adicionar
   foto"), seguindo a jornada de 10 imagens (capa em fundo branco, contexto, diferencial, medidas reais, uso, detalhe,
   benefício, o que acompanha, dúvidas, decisão).
2. Exportar para o ERP: adaptador do Olist (`POST /produtos` da API v3: conferir o que aceita para variações, kit,
   imagens e ficha, e a permissão de escrita em Produtos do aplicativo).

## Fotos do anúncio (etapa 2, 29/11/2026)

Aprovado pelo dono depois do teste comparativo (`lunna/relatorios/teste-imagens-ia/comparacao.html`).

**Regras**
- O produto nunca é inventado. Capa e fotos em fundo branco usam a **foto real recortada** (rembg no servidor,
  `bin/catalog_images.py`), centralizada em 1200×1200, fundo branco puro, sem texto, com sombra suave. Sem custo.
- **Cenas** (em uso, detalhe, ambiente, o que vem na caixa): a IA recebe as fotos reais e monta a cena. O pedido usa só
  dados confirmados da ficha (nome, marca, categoria, valor da variação) e proíbe textos, medidas e benefícios na imagem.
- **Conferência automática** de cada cena: modelo forte transcreve os textos letra por letra, lista as peças e compara
  formato e cor; em produto de cor (variação "Cor"/"Tom"), mede a cor do produto recortado nas duas fotos (Delta E > 18
  reprova). Reprovada → refeita uma vez; reprovada de novo → fica com o aviso para o usuário decidir.
- **Aprovação foto a foto**: tudo entra "aguardando aprovação"; o usuário aprova, reprova, gera de novo, troca por uma
  foto dele, muda a ordem e escolhe a capa (a primeira). Cada variação usa a foto real dela (até 3, anexadas na própria
  variação dentro da seção de fotos).
- Sequência da galeria: 1 capa (recorte) · 2–3 outros ângulos em fundo branco (as demais fotos reais) · artes com texto ·
  cenas.
- **Artes com texto** (29/11/2026): principal diferencial, medidas, benefício prático, o que acompanha, tira-dúvidas e
  resumo. O produto é o recorte real; o texto é desenhado pelo código (`bin/catalog_art.py`), nunca pela IA, com a mesma
  identidade em todas (fundo, cor de destaque tirada do produto, tipografia). Só dados confirmados da ficha: medidas e
  "o que vem no kit" saem direto da ficha/componentes; os demais a IA só escolhe e resume (`ArtText`) e o código
  confere — número que não está na ficha derruba a linha; arte sem dados suficientes não é criada e aparece como aviso.
  Sem preço, contato, selo ou certificação. O usuário edita o texto de cada arte antes de aprovar (redesenha sem custo).
- **Kit** (29/11/2026): capa, artes e cenas partem das fotos reais dos componentes (ficha do ERP com o SKU, senão o
  anúncio mais vendido do SKU), recortadas e montadas com as quantidades e tamanhos relativos (maior medida da
  embalagem). Kit por variação: um conjunto por variação, com os componentes daquela variação. A montagem é a
  referência das cenas e da conferência.
- Nada vai ao marketplace nem ao ERP.

**Venda a outras lojas (só o caminho; cobrança não feita)**
- Chave das imagens: da **plataforma** por padrão (`ENV LUNNA_PLATFORM_OPENROUTER_KEY`); `companies.image_key_source =
  "company"` usa a chave da empresa (Configurações › IA). Modelos (`catalog_image_model`, padrão
  `google/gemini-3-pro-image`; `catalog_image_check_model`, padrão `anthropic/claude-sonnet-5.5`) e limite diário de cenas
  (`image_daily_limit`, padrão 60) são da plataforma: não aparecem na tela.
- Cada chamada paga fica em `catalog_image_generations` (conta, usuário, produto, variação, cena, modelo, origem da chave,
  tentativa, situação gerada/aprovada/descartada/reprovada/falhou/conferida e custo real devolvido pela OpenRouter).

**API**: `POST /api/catalog_products/:id/images` (white, scenes, variation_keys; em segundo plano,
`Catalog::GenerateImagesJob`), `POST /api/catalog_products/:id/images/order`, `POST /api/catalog_product_assets/:id/review`,
`POST /api/catalog_product_assets/:id/regenerate`; `POST /api/catalog_products/:id/assets` aceita `variation_key`.
**Arquivos**: `app/services/catalog/images/` (config, tools, open_router, gallery, checker, generator), `bin/catalog_images.py`,
`app/models/catalog_image_generation.rb`; front `app/components/produtos/CatalogProductPhotos.vue`.

## API

- `GET/POST /api/catalog_products`, `GET/PATCH/DELETE /api/catalog_products/:id` (escrita: admin).
- `POST /api/catalog_products/:id/generate` (`replace`), `POST /api/catalog_products/:id/assets` (data URL),
  `GET/DELETE /api/catalog_product_assets/:id`, `GET /api/catalog_products/sku_search?q=`.

## Arquivos

**Front (`lunna-web`)**
- `app/pages/produtos/index.vue` (botão e lista "Criados no Lunna"), `app/pages/produtos/ia/[id].vue`
- `app/components/produtos/CatalogProductEditor.vue`, `SkuPicker.vue`; `app/lib/catalogProducts.ts`

**API (`lunna-api`)**
- `app/models/catalog_product.rb`, `catalog_product_asset.rb`; `db/migrate/20261126230000_create_catalog_products.rb`
- `app/services/catalog/evidence.rb`, `ai_draft.rb`; `app/controllers/catalog_products_controller.rb`

## Anunciar / Publicar (30/11/2026)

Botão "Anunciar" no Criar Produto com IA e na ficha do produto → `/produtos/anunciar/:id`.

1. Canal: só os conectados (hoje o Mercado Livre, botão amarelo com o logo). Outro canal entra em `Catalog::Publishing::Context#channels`.
2. "Quantos anúncios você vai publicar?" (passo próprio; `data.quantity_set`). Só depois abre o card Anúncios: tabela com
   título (contador), preço, Clássico = gold_special / Premium = gold_pro e EAN por variação; "Sugerir títulos" (IA, chave
   da plataforma, registrado em `catalog_image_generations`, finalidade `titulo`); planilha .xlsx ("Baixar modelo de
   planilha de anúncios" e "Fazer upload da planilha de anúncios", com prévia por linha).
3. Fotos do anúncio: todas as fotos do produto por variação; arrastar e soltar (ou setas) define a ordem (a primeira é a
   capa) e "Tirar" deixa a foto fora só desta publicação (`data.photos[slot] = { order, off }`; a foto continua no produto).
4. Descrição (HTML do ERP vira texto simples), ficha técnica e campos obrigatórios da categoria, embalagem, entrega,
   garantia, Anvisa/Conama.
5. Critérios para promoção: os mesmos da seção Promoções (margem mín./máx. ou valor mín./máx.; vazio = padrão da empresa;
   "Não automatizar promoções neste(s) anúncio(s)"). Ao publicar, viram o `MlPromotionSetting` de cada anúncio criado e a
   rotina de promoções (recuperação e conferência de hora em hora) cuida do resto. Sem campanha própria da publicação.
6. Conferência (`Checks`) e "Conferir no Mercado Livre" (POST /items/validate, não cria nada; margem no preço cheio).
7. Publicar (admin, confirmação): `Catalog::PublishJob` → `Publisher` (um anúncio por vez; User Products = um item por
   variação com family_name; modelo anterior = array variations; repetir não duplica).

Caminhos do ML usados: GET /sites/MLB/domain_discovery/search, /categories/:id, /categories/:id/attributes, /users/:id,
/trends/MLB/:cat, /sites/MLB/listing_prices, /users/:id/shipping_options/free, /flex/sites/MLB/users/:id/subscriptions/v1,
POST /items/validate; ao publicar: POST /pictures/items/upload, POST /items, POST /items/:id/description,
POST /flex/sites/MLB/items/:id/v2, GET /users/:id/items/search?seller_sku= (recuperação sem duplicar).

## Depois de criado: a mesma ficha dos produtos do ERP (11/12/2026, pedido do dono)
- Em Produtos, o quadro **"Criados no Lunna"** tem as mesmas colunas da lista do ERP (SKU, produto com a capa, situação,
  preço, custo, estoque, Full, total), busca por nome/SKU e contador. Rascunho/em revisão abre o Criar Produto com IA;
  **pronto** abre a mesma ficha dos produtos do ERP (`/produtos/ficha/lunna-<id>`), com "Editar", "Anunciar" e "Fotos e
  textos com IA".
- No editor da ficha, o produto do Lunna salva **só no Lunna** (não há "Salvar no Lunna e ERP" enquanto não estiver no
  ERP) e ganha os campos **Estoque** (`initial_stock`, usado no Anunciar) e **Custo** (`cost_price`) — no produto do ERP
  eles vêm do ERP e não são editáveis (`Erp::CatalogEdit::LUNNA_ONLY`).
- A API devolve `erp_stock` também para o produto do Lunna (estoque e custo cadastrados nele) e `stock_source`
  (`erp` | `lunna`), para a ficha mostrar igual.

## Exportação para o ERP (Olist): mapeamento preparado (ainda não existe exportação)
Quando a exportação for feita, ela usa o mesmo mapa da edição (`Erp::OlistProductWriter::PATHS`) e **ignora** os campos
que o Olist não tem, para não dar conflito nem erro:

| Lunna | Olist | Vai? |
|---|---|---|
| name | descricao | sim |
| sku, gtin, unit, ncm | sku, gtin, unidade, ncm | sim |
| cest, icms_origin | codigoEspecificadorSubstituicaoTributaria, origem | sim |
| warranty, notes, description | garantia, observacoes, descricaoComplementar | sim |
| price | precos.preco | sim |
| weight_net, weight_gross, package_width/height/length | dimensoes.* | sim |
| stock_control, min_stock, max_stock, location, preparation_days | estoque.* | sim |
| seo_title, seo_description, keywords, video_url | seo.* | sim |
| variações (sku, gtin, preço) e componentes do kit | variacoes / kit | sim |
| initial_stock | lançamento de estoque inicial (não é campo do cadastro) | à parte, depois de criar |
| cost_price | precoCusto | sim, só na criação |
| brand, category, supplier | marca, categoria, fornecedor (o Olist pede o código dele) | não (ignorado) |
| fotos | imagens (só por endereço público) | não (ignorado) |
| titles (títulos sugeridos), technical_sheet (ficha técnica livre), condition, sale_format, line, model, ai_* , images_job, publicações | — | não existem no Olist: ignorados |

### Exportar para o ERP (11/12/2026, construído)
- Botão "Exportar para o ERP" no Criar Produto com IA (habilitado com o produto **pronto** e salvo) e na ficha
  (`/produtos/ficha/lunna-<id>`). Abre a confirmação com o que vai e o que fica só no Lunna.
- `Erp::OlistProductExport`: procura o SKU no Olist; se já existe, não cria — oferece **vincular** a esse cadastro.
  Se não existe, cria (POST /produtos) com o mapa acima, lança o estoque inicial (balanço) e passa o produto para o ERP
  (`source: "erp"`, `erp_id`), registrando em `erp_exports["olist"]`. Avisos (ex.: componente do kit sem cadastro no
  Olist) aparecem na tela. Sem retentativa automática. Só administradores.
- `LUNNA_ERP_WRITES=off` (Lunna local) barra toda escrita no Olist no `Olist::Client`; produção grava normalmente.

## Imagens inéditas e guia de estilo das artes (14/12/2026)
- **Cenas (Criar Produto, Anúncios › Editar › Imagens e Curva ABC)**: as fotos anexadas são só a referência do PRODUTO
  (forma, cor, textos, peças, quantidade). O pedido à IA proíbe copiar cenário, fundo, pessoa, penteado, pose,
  enquadramento e composição, e sorteia uma direção (ângulo, luz, composição) por imagem (`Gallery.variety`).
- **Conferência**: além da fidelidade do produto, marca `copia_da_referencia` quando a imagem é a mesma foto com pequenas
  mudanças (mesmo cenário E mesma pessoa/arrumação) — reprova. Outro ambiente com pose parecida não é cópia.
- **Capa**: o padrão continua o recorte da foto real (sem custo, produto inalterado). Opção nova "Capa gerada pela IA
  (fundo branco)" (`capa_ia`), desmarcada por padrão.
- **Excluir e gerar nova**: tira a imagem da galeria e gera outra; a proposta da excluída (cena + direção; ou molde,
  estilo e título da arte) vai como "evite". Na arte, troca de estilo e inverte a disposição.
- **Estilos de arte** (`bin/catalog_art3.py`, `ArtRender::STYLES`), mesma identidade (Montserrat + paleta tirada do
  produto), alternados na galeria a partir de um sorteado:
  - `classico`: degradê com luz de estúdio, sobretítulo e cartões com ícone (o de antes) — FORA do rodízio desde a v0.8.1
    (o dono achou com cara de "padrão de IA"); só redesenha artes antigas;
  - `faixa`: faixa sólida na cor de destaque no alto, título branco ExtraBold, destaque sublinhado; itens com barra lateral;
  - `editorial`: fundo liso claro, título Black com barra grossa de destaque ao lado, itens numerados 01/02/03 com fios;
  - `minimal`: fundo branco, título centralizado SemiBold, destaque sublinhado, itens numerados finos sem caixas.
  Páginas ímpares invertem a disposição (produto de um lado, texto do outro).
- **Texto das artes**: curto, concreto, com dados do produto (números, material, uso). Proibido clichê ("feito para",
  "pensado para", "cada detalhe", "eleve", "transforme", "descubra", "perfeito para", "o melhor"), exclamações e inglês
  que não esteja nos dados; um assunto por página.

## Imagens v2 (v0.9.1, 14/12/2026)
- Capa e fundo branco gerados pela IA (`capa_ia`, `branco_ia` arranjo, `branco_ia_2` detalhe) são o padrão; o recorte da
  foto real virou opção desmarcada. Galeria limitada a 10 imagens por anúncio (`Gallery::MAX_GALLERY`); 12 é só para as
  fotos de referência.
- Artes compostas pela própria IA de imagem (`ArtAi`), com o texto exato conferido letra por letra e o produto conferido;
  abordagens editoriais (foto inteira, tipografia, revista, chamadas com linhas finas, medidas). Proibido cartão com ícone
  em círculo, selo em caixa-alta e palavra colorida. Duas reprovações: a página sai no molde do Lunna (art3).
- Pessoas: cada imagem com pessoa usa uma pessoa diferente (`Gallery::PEOPLE`, variando idade, etnia e cabelo), diferente
  das fotos de referência e das outras imagens da galeria — também no "Excluir e gerar nova" (a pessoa fica no `check`).
- "Excluir e gerar nova" abre uma caixa de orientação; o texto vai junto com o "evite" da imagem excluída.

## v0.9.2 (14/12/2026)
- Diretor de arte: resposta cortada por tamanho travava a geração ("não devolveu um projeto válido"). Limite de resposta
  12.000 tokens; se vier cortada, 2ª tentativa mais curta; se falhar, a mensagem diz o motivo real (cortada, vazia ou
  artes descartadas por dados não confirmados).
- Limite de 10 fotos: capa, fundo branco e cenas têm prioridade; as artes ficam com o que sobra (sem espaço, o diretor
  nem é chamado). A tela mostra "X de 10 fotos" antes de gerar.
- Fotos de referência: o botão "Anexar fotos" e a caixa de colar sumiam na 6ª foto (sobra da regra antiga); agora até
  12. Fotos dos SKUs de referência também até 12.
