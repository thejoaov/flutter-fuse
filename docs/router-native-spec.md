# Fuse Router — rotas em SwiftUI e Jetpack Compose

**Desenho aprovado na Q36 · Implementação e [evidências de validação](router-native-validation.md)**

O app pode misturar telas Flutter, SwiftUI e Compose na mesma árvore de arquivos. No [exemplo](../examples/native_routes), um perfil nativo abre uma seleção em Flutter, recebe a cidade e a devolve à origem.

Esta especificação complementa o [contrato do Fuse Router](router-spec.md). A numeração Q1–Q35 é local a este documento. Continuam valendo as regras do roteador para resolução de caminhos, grupos, instâncias, pilhas, foco, acesso e restauração, com as adaptações descritas aqui. Os [critérios de aceitação](#criterios) descrevem os cenários da integração. A página de validação distingue os testes em dispositivo dos testes de widget.

O [gerador de rotas](../packages/fuse_router_generator/README.md) descobre telas nas três linguagens. O [fuse_native](../packages/fuse_native/README.md) hospeda as telas SwiftUI e Compose. Use `dart run fuse_cli native setup` para revisar o plano de integração e `dart run fuse_cli native setup --apply` para aplicá-lo em projetos existentes. O prebuild incorpora a mesma sincronização.

## 1. Uma rota, várias implementações

```text
lib/app/
├── _layout.dart
├── (home)/
│   └── index.dart
├── (search)/
│   ├── search.swift
│   └── _components/
│       └── SearchRow.swift
└── (profile)/
    └── profile.kt
```

Com essa árvore, o iOS exibe Início e Busca. O Android exibe Início e Perfil. A web exibe apenas Início. Os grupos permanecem fora da URL pública.

| Arquivos de uma rota | iOS | Android | Web e desktop |
| --- | --- | --- | --- |
| `index.dart` | Flutter | Flutter | Flutter |
| `search.swift` | SwiftUI | Ausente | Ausente |
| `profile.kt` | Ausente | Compose | Ausente |
| `search.swift`, `search.dart` | SwiftUI | Flutter | Flutter |
| `search.swift`, `search.kt`, `search.dart` | SwiftUI | Compose | Flutter |

- **Q1.** A view nativa ocupa o corpo de uma rota Flutter por meio de uma platform view. O motor do `fuse_router` controla a pilha, as transições, as abas, os gestos de Voltar, os links, as proteções e os resultados. Abrir uma tela nativa cria uma entrada nessa mesma pilha.
- **Q2.** Depois da configuração inicial do app, basta criar o arquivo Swift ou Kotlin da tela. O Fuse gera o contrato de integração com `fuse_native` e o widget Dart que hospeda a view. O autor da tela dispensa tanto o arquivo `*.native.dart` quanto um widget intermediário escrito à mão.
- **Q3.** Cada plataforma registra somente os destinos que consegue exibir. Uma rota ausente fica fora das abas e dos demais menus automáticos. Quando nenhuma rota disponível corresponde ao link, o roteador segue o fluxo de `+not-found`.
- **Q4.** Arquivos com o mesmo caminho relativo e extensões diferentes implementam a mesma rota. A plataforma prefere sua implementação nativa e recorre a Dart quando ela falta. Remover `search.kt` preserva `/search` no Android se existir `search.dart`. Os arquivos irmãos geram uma única definição de rota e um único botão de aba.
- **Q5.** Os layouts continuam em `_layout.dart`, inclusive os que usam `Slot`, `Stack`, `Tabs`, `NativeTabs` ou `Drawer`. Telas aceitam as três linguagens, inclusive `index`, `[id]` e `[...slug]`. A primeira versão exclui layouts Swift e Kotlin.
- **Q35.** As entradas nativas são uma `View` SwiftUI ou uma função `@Composable`. Para usar componentes existentes, a tela pode incorporar UIKit via `UIViewRepresentable` ou uma `android.view.View` via `AndroidView`.

## 2. Descoberta e nomes

- **Q6.** O gerador infere a única candidata acessível no arquivo. O nome da declaração é livre. Uma tela `profile/[id].swift` pode declarar `ProfileScreen`. Auxiliares privados ficam fora da seleção.
- **Q30.** Se houver várias candidatas, colocar `// @FuseRoute` imediatamente acima da declaração escolhida, antes dos atributos ou anotações que fazem parte dela. A marcação é um comentário interpretado pelo gerador nas duas linguagens. Na ausência de uma entrada identificável ou com várias marcações concorrentes, diagnosticar o arquivo e as candidatas.
- **Q27.** Reservar `_components/` em qualquer nível da árvore para auxiliares. Os arquivos Swift e Kotlin participam da compilação de sua plataforma e ficam fora da descoberta de rotas.
- **Q28.** A exclusão vale para a árvore inteira de `_components/`, inclusive widgets Dart e contratos `*.native.dart`. O `fuse_native` continua descobrindo seus contratos. Cada fonte nativa entra uma única vez na compilação.
- **Q29.** O build deve acomodar arquivos com o mesmo nome em pastas distintas, como `(home)/index.swift` e `(search)/index.swift`, preservando os caminhos originais do app. Se dois tipos colidirem no mesmo módulo Swift, o diagnóstico deve indicar os dois arquivos e sugerir nomes distintos, como `HomeScreen` e `SearchScreen`.

## 3. Parâmetros e navegação nativa

Considere `lib/app/profile/[id].swift` e `lib/app/profile/[id].kt`. Ambos recebem `/profile/0042?tab=posts`. Nestes exemplos, `/search` tem uma implementação disponível apenas em algumas plataformas. O comentário demonstra a seleção explícita da entrada quando o arquivo também contém outras candidatas.

### SwiftUI

```swift
import SwiftUI

// @FuseRoute
struct ProfileScreen: View {
    let id: String
    @FuseQuery var tab: String?
    @Environment(\.fuseRouter) private var router

    var body: some View {
        VStack {
            Text(id)
            Text(tab ?? "overview")
            if router.canOpen(Routes.search()) {
                Button("Buscar") {
                    router.push(Routes.search())
                }
            }
        }
    }
}
```

### Jetpack Compose

```kotlin
// @FuseRoute
@Composable
fun ProfileScreen(id: String, @FuseQuery tab: String? = null) {
    val router = LocalFuseRouter.current
    Column {
        Text(id)
        Text(tab ?: "overview")
        if (router.canOpen(Routes.search())) {
            Button(onClick = { router.push(Routes.search()) }) {
                Text("Buscar")
            }
        }
    }
}
```

- **Q7.** Injetar segmentos em propriedades SwiftUI e argumentos Compose homônimos quando declarados. O ID acima é o texto `"0042"`. Um catch-all recebe os segmentos em ordem como `[String]` ou `List<String>`. O contexto nativo oferece os parâmetros mesmo sem declaração na entrada.
- **Q8.** Somente `@FuseQuery` solicita injeção de query. Aceitar ausência por tipo anulável ou valor padrão. Preservar o padrão quando a chave faltar. Uma string recebe o primeiro valor e uma lista recebe todos em ordem. Na leitura combinada, o caminho prevalece sobre uma query de mesmo nome, que continua acessível separadamente.
- **Q9.** Gerar auxiliares de URL em Dart, Swift e Kotlin com a união das queries declaradas para o mesmo destino. Se somente Swift declarar a query escalar `tag`, Dart também oferece `Routes.search(tag: 'dart')`. Cada entrada recebe apenas os argumentos que declarou. Um conflito como `String` versus lista para a mesma chave interrompe a geração com os caminhos das declarações incompatíveis.
- **Q10.** Gerar auxiliares para todos os destinos nas três linguagens. `router.canOpen(href)` consulta a disponibilidade na plataforma atual. Uma tela protegida pode existir e ainda exigir autorização. A tentativa de navegação sempre passa pelas proteções.
- **Q11.** Disponibilizar a instância que hospeda a tela via `@Environment(\.fuseRouter)` e `LocalFuseRouter.current`, inclusive para componentes filhos. Em apps com roteadores isolados, os comandos atuam na instância de origem.
- **Q12.** Aceitar comandos do contexto nativo somente enquanto a instância de origem tiver foco. Verificar isso no motor ao aplicar o comando. Uma resposta de busca que chega após a troca de aba deve informar que a navegação foi rejeitada e preservar as pilhas e a URL. Voltar à mesma URL em outra instância não torna o contexto antigo válido.

## 4. Resultados e cancelamento

O usuário abre a seleção de cidades em uma tela nativa. A seleção pode ser feita em Flutter ou na linguagem nativa da plataforma em execução. O destino pode concluir a seleção com `fuse.router.back(result: 'Fortaleza')` em Dart. O fluxo inverso também deve funcionar.

| Decisão | Evento | Comportamento |
| --- | --- | --- |
| **Q13** | A origem aguarda um resultado tipado | Swift usa `async/await` e Kotlin usa uma função `suspend`. Verificar o foco na abertura. Entregar o resultado à instância original, inclusive enquanto ela estiver sem foco. |
| **Q14** | O destino fecha sem seleção | Entregar `nil` ou `null`. Distinguir por erros específicos origem sem foco, comando rejeitado e resultado de tipo incompatível. Uma saída bloqueada mantém a espera pendente. |
| **Q15** | A origem é removida, inclusive por logout | Encerrar a espera com erro de cancelamento e ignorar respostas tardias. Trocar de aba com a origem ainda montada preserva a espera. |
| **Q16** | O app cancela a Task ou coroutine da origem | Cancelar somente a espera. O destino continua aberto, inclusive quando a tarefa foi cancelada automaticamente ao perder foco. |
| **Q17** | Um valor cruza a ponte nativa | Aceitar os tipos do contrato atual do `fuse_native`, com conversão explícita de objetos próprios pelo app. |

Os tipos da Q17 correspondem a `bool`, `int`, `double`, `String`, `Uint8List`, `List<T>` e `Map<String, T>` em Dart, com os respectivos equivalentes nativos. As coleções podem ser aninhadas e conter valores anuláveis. O resultado nulo no nível externo fica reservado ao encerramento sem seleção. O contrato se aplica às chamadas que atravessam a ponte.

## 5. Saída, foco e proteção

- **Q18.** A tela nativa declara `canPop` e recebe um evento de tentativa de saída bloqueada. O Fuse sincroniza a permissão com o `PopScope` antes do gesto, para que o Flutter já conheça a decisão ao iniciar o Voltar. Aplicam-se as mesmas regras de bloqueio para `replace`, mudanças de caminho e operações que removem várias telas. A revogação de acesso prevalece.
- **Q19.** O evento expõe `attempt.retry()`. A confirmação retoma uma única vez a parte restante da operação original, preservando o destino. Se `dismissAll()` fechou Prévia e parou em Formulário, a confirmação continua a partir de Formulário. Os demais bloqueios continuam valendo. Perder o foco ou mudar de sessão invalida a tentativa, mesmo se o usuário voltar à tela.
- **Q20.** Oferecer `.fuseFocusEffect` no SwiftUI e `FuseFocusEffect` no Compose, com limpeza, dependências e `onlyWhenAppActive`. O foco acompanha a navegação do Fuse. Uma aba inativa ou uma tela coberta por modal Flutter pode continuar montada com o efeito suspenso. Cancelar um gesto de Voltar preserva o efeito. Confirmá-lo transfere o foco uma vez.
- **Q21.** Uma `.sheet` SwiftUI ou um `Dialog` Compose local preserva o foco da rota por padrão. Oferecer um modificador para pedir suspensão explícita durante a apresentação. Ao encerrar a suspensão, reavaliar o foco e a atividade do app antes de reiniciar o efeito.
- **Q34.** Em `pending`, uma entrada nova aguarda sem criar a view privada. Para uma entrada já autorizada, suspender o foco, ocultar o conteúdo e bloquear interações. Preservar a view se a plataforma garantir esse isolamento. Caso contrário, desmontá-la e recriá-la somente após autorização, com possível perda de estado local não salvo. Negativa ou troca de identidade descarta o estado anterior, inclusive nas abas inativas.

## 6. Limites visuais e recuperação

- **Q31.** O Flutter atribui a área da tela à view nativa. Expor pelo contexto os recuos restantes das barras do sistema e do teclado, considerando o que o layout já consumiu. Uma `SafeArea` aplicada pelo layout deve ser descontada uma única vez.
- **Q32.** Na borda reservada ao gesto de Voltar, o sistema ou o roteador tem prioridade. No restante da tela, uma view como um carrossel horizontal recebe os arrastos normalmente.
- **Q33.** Se o Flutter receber um erro recuperável ao criar uma implementação nativa presente, exibir erro e ação de tentar novamente. Permitir que o app personalize a recuperação. A escolha de Dart na Q4 depende da ausência da implementação na plataforma. Uma falha de criação mantém o destino e a implementação selecionada. Essa garantia se limita aos erros que chegam ao Flutter.

## 7. Configuração de projetos e compilação

- **Q26.** O app adiciona `fuse_native` explicitamente para usar telas Swift ou Kotlin. Apps com telas Dart que usam apenas `NativeTabs` e `NativeToolbar` continuam dependendo somente de `fuse_router` em execução. Se faltar `fuse_native` em um projeto com rotas nativas, informar a dependência e os passos de configuração.
- **Q22.** Suportar projetos nativos mantidos manualmente e projetos gerados pelo prebuild. Ambos devem incluir no build as fontes da plataforma e o código gerado.
- **Q23.** Compartilhar a configuração de Xcode e Gradle com todo o `fuse_native`, inclusive contratos `@NativeView` e `@NativeModule` existentes. Um app misto configura cada projeto uma única vez.
- **Q24.** Em projetos manuais, oferecer `fuse native setup`. Mostrar as mudanças antes de aplicá-las, preservar as personalizações e permitir repetição sem duplicar registros. Se a estrutura não for reconhecida, explicar quais passos devem ser realizados manualmente. O fluxo manual preserva as pastas nativas do app.
- **Q25.** Após o setup ou prebuild inicial, o próximo `flutter run` ou `flutter build` deve sincronizar adições, renomeações e exclusões de fontes Swift e Kotlin antes da compilação. Atualizar as referências de compilação e o código gerado, removendo referências obsoletas. Alterações de código nativo exigem recompilação. O fluxo padrão dispensa watcher, nova execução do setup e comandos adicionais do Fuse para essas mudanças.

O [fluxo atual de módulos nativos](../apps/docs/content/docs/native-modules/workflow.pt.mdx) é a referência para testar a migração. O [gerador](../packages/fuse_router_generator/README.md) e o [adaptador para build_runner](../packages/fuse_router_builder/README.md) devem concordar sobre os destinos, os parâmetros e os diagnósticos da árvore mista.

<a id="criterios"></a>

## 8. Critérios de aceitação

Marcar um item quando todos os cenários tiverem evidência. A [matriz de validação](router-native-validation.md) registra a cobertura parcial e os resultados de cada plataforma.

- [x] **N01 · Descoberta e plataformas (Q1–Q5, Q35).** Compilar a árvore inicial em iOS, Android e web. Conferir abas e links ausentes. Adicionar os arquivos irmãos de `search` e repetir a matriz. Verificar que há uma única entrada por destino, que os layouts Dart envolvem a view e que não foi necessário escrever um contrato intermediário.
- [x] **N02 · Seleção e colisões (Q6, Q27–Q30).** Inferir uma candidata com auxiliares privados. Testar nenhuma, uma e duas marcações entre várias candidatas. Compilar dois arquivos `index.swift` em grupos diferentes. Provocar um conflito de tipos no mesmo módulo e conferir o diagnóstico. Misturar auxiliares e contratos em `_components/` sem gerar destinos ou entradas de build duplicadas.
- [x] **N03 · Parâmetros (Q7–Q10).** Abrir `/profile/0042?id=99&tag=a&tag=b`. Conferir o ID textual, o acesso separado à query, listas ordenadas, ausência e padrões. Repetir com catch-all. Gerar uma query declarada somente em Swift nas três linguagens. Provocar conflito de tipos e verificar os dois arquivos no erro. Comparar `canOpen` para uma rota exclusiva e outra protegida.
- [x] **N04 · Instâncias (Q11–Q12).** Montar dois roteadores, navegar a partir de um componente filho e verificar a pilha afetada. Concluir uma busca com a origem em aba inativa e depois de removê-la. Conferir a rejeição, a URL e ambas as pilhas.
- [x] **N05 · Resultados (Q13–Q17).** Em cada sistema, abrir uma seleção nos sentidos Flutter → nativo, nativo → Flutter e nativo → nativo. Exercitar valor confirmado, fechamento sem seleção, incompatibilidade de tipo, bloqueio, origem sem foco e rejeição. Cancelar a espera com o destino aberto e remover a origem por logout. Garantir conclusão única e ausência de entrega à próxima sessão.
- [x] **N06 · Proteção de saída (Q18–Q19).** Bloquear um formulário entre a raiz e uma prévia. Tentar Voltar, `replace`, mudança de ID e `dismissAll()`. Confirmar uma operação, repetir a mesma tentativa e testar sua expiração após perda de foco ou troca de sessão. Revogar acesso durante a confirmação.
- [ ] **N07 · Foco (Q20–Q21).** Registrar execuções e limpezas com troca de aba, mudança de dependência, modal Flutter, modal local com e sem suspensão, app inativo e gestos confirmados ou cancelados. Verificar que uma view ainda montada pode estar sem foco.
- [x] **N08 · Integração de build (Q22–Q26).** Testar um app manual e um app com prebuild em cada plataforma móvel. Incluir uma rota nativa, um módulo e uma view com contrato próprio. Repetir o setup e verificar as personalizações. Criar, renomear e excluir fontes usando apenas os comandos padrão do Flutter após a configuração. Repetir em um app Dart com barras nativas sem `fuse_native`. Conferir o diagnóstico de dependência ausente e as instruções para estrutura desconhecida.
- [ ] **N09 · Área e gestos (Q31–Q32).** Abrir o teclado, variar a aplicação de `SafeArea` e conferir os recuos. Arrastar um carrossel no centro e iniciar Voltar pela borda, incluindo cancelamento no iOS e Voltar preditivo no Android.
- [ ] **N10 · Falha e isolamento (Q33–Q34).** Simular falha recuperável de criação com alternativa Dart disponível e repetir a criação no mesmo destino. Colocar um formulário privado em `pending` com teclado aberto, verificar visibilidade, interação e foco. Exercitar preservação segura, desmontagem quando necessária, autorização, negativa e mudança de identidade.
