# Marca do RunnerBay

Guia curto para usar o logo, as cores, a tipografia e o tom de voz. Os arquivos ficam em [`brand/`](../../brand).

**Posicionamento.** Para quem tem um Mac ou um host Linux e repositórios privados, o RunnerBay dá a cada projeto um runner próprio e só mexe no que consegue identificar.

**Personalidade.** Cuidadoso, franco, direto e caseiro, no sentido de rodar na sua própria máquina.

## Logo

O símbolo é uma baia ocupada. A haste e o braço formam um "r" e também a vaga. A peça colorida é o runner atracado, com a proa para dentro e a popa alinhada à borda.

![Logos em cores e em uma cor, sobre fundo claro e escuro](preview/logos.png)

| Arquivo | Quando usar |
| --- | --- |
| `logo-horizontal.svg` e `logo-horizontal-dark.svg` | Primeira escolha, em fundo claro e escuro |
| `logo-mark.svg` e `logo-mark-dark.svg` | Quando o nome já aparece por perto |
| `logo-mono.svg` e `logo-mark-mono.svg` | Uma cor. Seguem o tema do sistema ou a propriedade `color` se o SVG estiver embutido no HTML |
| `logo-mono-white.svg` | Uma cor, sempre branco, para fundo escuro fixo |
| `favicon.svg`, `favicon-32.png` e `favicon-180.png` | Aba do navegador e ícone de toque |
| `banner.svg` e `social-preview.png` | README e prévia de links do GitHub |

O símbolo ocupa uma grade de 64 × 64 com módulo de 8. A haste tem 2 módulos, o vão tem 1 e o runner tem 3. Em 16, 32 e 64 px, as bordas retas coincidem com a grade de pixels. O letreiro foi desenhado para o projeto e não corresponde a uma fonte instalável.

### Área de respeito e tamanho mínimo

- Deixe livre ao redor do logo a largura da haste do símbolo, 2 módulos. Os arquivos do símbolo já incluem 1 módulo de margem.
- Use o símbolo a partir de 16 px e o logo horizontal a partir de 24 px de altura. Abaixo de 24 px, use só o símbolo.

![Teste do símbolo, da versão de uma cor e do favicon em 16, 32 e 64 px](preview/legibilidade.png)

### Usos incorretos

- Não separe o runner da baia, não mude sua posição e não inverta sua direção.
- Não use o runner amarelo sobre fundo claro. O contraste cai para 1,6:1. Use a versão clara, com laranja.
- Não troque as cores, não aplique degradê, sombra ou contorno e não incline nem estique o logo.
- Não coloque o logo sobre foto ou textura. Use um fundo liso.
- Não recrie o letreiro com uma fonte e não combine o logo com marcas de terceiros.

No texto corrido, escreva **RunnerBay**. O comando e o letreiro usam `runnerbay`.

## Cores

| Nome | Hex | Papel |
| --- | --- | --- |
| Petróleo | `#0B4A52` | Primária. Baia, fundos de marca, ações |
| Farol | `#FFC233` | Secundária em fundo escuro ou petróleo. O runner |
| Boia | `#D97000` | Secundária em fundo claro. O runner |

Branco sobre Petróleo tem 9,9:1 e Farol sobre Petróleo tem 6,1:1. Use a cor secundária em um único ponto por composição. Ela indica o que está ativo.

### Tema claro

As razões de contraste são contra `bg` e `surface`, nesta ordem. O mínimo AA é 4,5:1 para texto e 3:1 para elementos gráficos.

| Token | Hex | Contraste | Uso |
| --- | --- | --- | --- |
| `bg` | `#FFFFFF` | — | Fundo |
| `surface` | `#F1F6F6` | — | Blocos e painéis |
| `border` | `#C3D2D3` | 1,5:1 e 1,4:1 | Divisória decorativa |
| `border-strong` | `#6F8789` | 3,8:1 e 3,4:1 | Contorno de campo |
| `text` | `#12282C` | 15,3:1 e 14,0:1 | Texto |
| `text-muted` | `#4A6164` | 6,5:1 e 6,0:1 | Texto de apoio |
| `primary` | `#0B4A52` | 9,9:1 e 9,1:1 | Links e botões |
| `primary-hover` | `#083A41` | 12,4:1 e 11,3:1 | Estado hover |
| `on-primary` | `#FFFFFF` | 9,9:1 e 12,4:1 | Texto sobre primária |
| `secondary` | `#D97000` | 3,3:1 e 3,0:1 | Destaque gráfico |
| `secondary-text` | `#A14F00` | 5,7:1 e 5,2:1 | Destaque em texto |
| `success` | `#17734A` | 5,8:1 e 5,3:1 | Sucesso |
| `error` | `#B8173A` | 6,5:1 e 5,9:1 | Erro |
| `warning` | `#8A5300` | 6,3:1 e 5,8:1 | Aviso |

### Tema escuro

| Token | Hex | Contraste | Uso |
| --- | --- | --- | --- |
| `bg` | `#0A1B1F` | — | Fundo |
| `surface` | `#12282C` | — | Blocos e painéis |
| `border` | `#2C4448` | 1,7:1 e 1,4:1 | Divisória decorativa |
| `border-strong` | `#6F8789` | 4,6:1 e 4,0:1 | Contorno de campo |
| `text` | `#E6F0F0` | 15,2:1 e 13,2:1 | Texto |
| `text-muted` | `#A3B8BA` | 8,5:1 e 7,4:1 | Texto de apoio |
| `primary` | `#7CC7CF` | 9,1:1 e 8,0:1 | Links e botões |
| `primary-hover` | `#A2DBE1` | 11,5:1 e 10,0:1 | Estado hover |
| `on-primary` | `#0A1B1F` | 9,1:1 e 11,5:1 | Texto sobre primária |
| `secondary` | `#FFC233` | 10,9:1 e 9,5:1 | Destaque gráfico |
| `secondary-text` | `#FFC233` | 10,9:1 e 9,5:1 | Destaque em texto |
| `success` | `#5FD09A` | 9,2:1 e 8,0:1 | Sucesso |
| `error` | `#FF8FA0` | 8,1:1 e 7,0:1 | Erro |
| `warning` | `#FFA95C` | 9,3:1 e 8,1:1 | Aviso |

`on-primary` é o texto sobre `primary` e `primary-hover`. A tabela mostra as razões contra essas duas cores.

Acompanhe toda cor de estado com uma palavra ou um ícone. Aviso e cor secundária são próximos, então a cor sozinha não basta.

## Tipografia

| Papel | Fonte | Pesos | Alternativas |
| --- | --- | --- | --- |
| Títulos e interface | [Familjen Grotesk](https://fonts.google.com/specimen/Familjen+Grotesk) | 500 e 700 | Helvetica Neue, Arial, sans-serif |
| Código e comandos | [Sometype Mono](https://fonts.google.com/specimen/Sometype+Mono) | 400 e 500 | SF Mono, Menlo, Consolas, monospace |

As duas usam a SIL Open Font License e cobrem os acentos do português. Os arquivos de fonte não estão no repositório. Nos SVGs da marca, o texto já está convertido em paths.

## Tom de voz

1. **Diga o que acontece e o que não acontece.**
   Sim: "Instalar a CLI não cria máquinas, não registra runners e não altera workflows."
   Não: "Instalação segura e sem complicações!"
2. **No erro, aponte a próxima ação.**
   Sim: "Seleção ambígua. Informe --mode."
   Não: "Ops, algo deu errado."
3. **Separe o que foi testado do que é experimental.**
   Sim: "Container Linux executou jobs reais. Windows com UTM é experimental."
   Não: "Suporte completo a todos os sistemas."
4. **Use verbos diretos e nenhum superlativo.**
   Sim: "Pare a primeira VM antes de registrar a segunda."
   Não: "A forma mais rápida e poderosa de rodar seu CI."

A metáfora da baia fica no nome e no desenho. Nos textos, use os termos do GitHub: runner, job, etiqueta e workflow.

## Tokens

[`brand/tokens.css`](../../brand/tokens.css) traz variáveis CSS com o prefixo `--rb-`. O tema escuro segue o sistema e pode ser forçado com `data-theme="dark"` ou evitado com `data-theme="light"`. [`brand/tokens.json`](../../brand/tokens.json) repete os valores. Altere os dois no mesmo commit.

```css
.botao {
  background: var(--rb-color-primary);
  color: var(--rb-color-on-primary);
  font-family: var(--rb-font-display);
  border-radius: var(--rb-radius-sm);
}
```

### Onde aplicar

O projeto hoje só tem CLI, sem interface gráfica ou site. Se essas superfícies surgirem:

- **Site ou documentação publicada:** `tokens.css` na folha base, `favicon.svg` e `favicon-180.png` no `<head>`, `social-preview.png` em `og:image`.
- **App ou item de barra de menus:** `tokens.json` como fonte das cores e `logo-mark-mono.svg` como base do ícone.
- **Saída do terminal:** hoje é texto sem cor. Se ganhar cor, use as cores ANSI do tema do usuário para sucesso, aviso e erro, não os hexadecimais da marca.

## Regerar os PNGs

Depois de editar um SVG, rode na raiz do repositório, com `rsvg-convert` instalado:

```bash
rsvg-convert -w 32 -h 32 brand/favicon.svg -o brand/favicon-32.png
rsvg-convert brand/social-preview.svg -o brand/social-preview.png
```

`favicon-180.png` usa o mesmo desenho sem cantos arredondados, porque o iOS aplica a própria máscara.
