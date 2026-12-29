# Validação das rotas SwiftUI e Compose

A [especificação](router-native-spec.md) define o comportamento. O [exemplo](../examples/native_routes) mostra a API e o fluxo de instalação. Este registro identifica o que foi observado com Flutter 3.50.3 e Dart 3.14.3.

## Resultados por plataforma

| Plataforma | Verificação |
| --- | --- |
| Simulador iPhone 18 Pro | O perfil SwiftUI exibiu o ID `0042`, o padrão `overview` e as tags em ordem. A seleção Flutter devolveu Fortaleza e a seleção SwiftUI devolveu Recife. Bloquear e confirmar a saída devolveu Recife à tela inicial. O teste de integração também exercitou resultados aninhados e foco. |
| Emulador Pixel 10a, Android 17 | O perfil Compose recebeu `0042` e as tags. A seleção Flutter devolveu Fortaleza ao perfil e à tela inicial. Duas views Compose sobrepostas travaram na primeira verificação manual com texturas. Com composição híbrida, o teste de integração completou as duas navegações Compose, o bloqueio e a confirmação de saída. A automação manual de acessibilidade havia falhado nesse emulador. |
| Web | O exemplo compilou para web. Os testes em Chrome com JavaScript e WebAssembly abriram o perfil Dart, devolveram o ID e verificaram a ausência dos dois destinos exclusivos de celular. |

O [teste de integração](../tool/native_routes/run.sh) cria um projeto Flutter temporário. Ele compara o projeto antes e depois da prévia, aplica o setup duas vezes, verifica uma personalização do Gradle e compila também os contratos Battery e Player em `_components/`. A origem abre três vezes a rota nativa `/reply/0042/books?tag=a&tag=b&slug=99`. A tela confere o catch-all, a ordem das tags e a precedência do caminho sobre a query. O primeiro retorno contém um mapa com uma lista de strings e um valor nulo. O segundo exige uma string e deve falhar com `typeMismatch`. Na terceira abertura, a origem cancela a Task ou coroutine que aguardava a resposta e deixa a tela de destino concluir. A origem verifica quatro ativações e três limpezas de foco antes de solicitar a saída. O formulário bloqueia essa saída e usa `attempt.retry()` para entregar o resultado ao Flutter.

## Critérios

| Critério | Evidência e limites |
| --- | --- |
| N01 | [Manifesto por plataforma](../examples/native_routes/test/platform_test.dart), seleção de implementação e menus do exemplo. A descoberta inclui grupos. O teste monta os destinos disponíveis em grupos, confere as abas automáticas e abre um destino ausente para verificar a tela de rota desconhecida. |
| N02 | [Testes de geração](../packages/fuse_router_generator/test/native_routes_test.dart) para inferência, marcadores e colisões. O build iOS compilou dois arquivos `index.swift` em grupos distintos. Os projetos mistos compilaram a view e o módulo com contrato no mesmo diretório de auxiliares. |
| N03 | Geração de catch-all, união de queries e conflitos, preservação de zeros e listas, e [testes da ponte](../packages/fuse_router/test/native_route_test.dart) para colisão entre caminho e query. O catch-all também foi exercitado nas telas SwiftUI e Compose. |
| N04 | Dois roteadores simultâneos com a mesma URL, aba inativa, modal Flutter, troca de sessão e cancelamento de esperas na ponte. |
| N05 | Seleções nos dois sentidos com Flutter e entre telas nativas. Incompatibilidade de tipo nos dois dispositivos. A ponte cobre rejeição, fechamento sem valor, cancelamento e resposta tardia. O teste de integração cancela uma Task no iOS e uma coroutine no Android. |
| N06 | Os dois dispositivos confirmaram uma saída bloqueada. Testes de widget cobrem alteração de caminho, bloqueio de replace, dispensa parcial, confirmação única, expiração após perda de foco, revogação de acesso durante a confirmação e troca de conta. |
| N07 | Contagem de efeitos e limpezas nas duas implementações. A ponte cobre diálogo Flutter e suspensão explícita. Os testes do roteador cobrem ciclo de vida e gesto cancelado. Apresentações locais com teclado precisam de verificação visual em aparelho. |
| N08 | Builds locais em projetos manuais e com prebuild para os dois sistemas, inclusive com Battery e Player. Criação, renomeação e remoção de fontes alteraram os registros usando apenas `flutter build`. A [CLI](../packages/fuse_cli/test/native_modules_test.dart) cobre estrutura desconhecida e repetição do setup. A [comparação dos geradores](../tool/test_router_generation.sh) cobre projeto Dart sem a dependência, mistura de linguagens e diagnóstico de dependência ausente. |
| N09 | Testes de widget com SafeArea, inset do teclado, arrasto central, cancelamento e conclusão do gesto Cupertino. Ainda falta a verificação manual com carrossel nativo, teclado real e gesto preditivo Android. |
| N10 | [Falha simulada de criação](../packages/fuse_native/test/runtime_test.dart) nas duas plataformas e recuperação na mesma URL. Os testes cobrem a abertura pendente, suspensão do foco, autorização, negativa e mudança de identidade. A ponte desmonta a superfície durante `pending` e troca o canal ao remontar. Não foi verificado visualmente o caso de revogação com teclado aberto. |

## Como reproduzir

Execute na raiz com o SDK do workspace. Substitua os identificadores pelos dispositivos de teste disponíveis.

```sh
dart analyze --fatal-infos
dart format --output=none --set-exit-if-changed packages examples/native_routes/lib examples/native_routes/test
./tool/test.sh
./tool/test_router_generation.sh
./tool/native_routes/run.sh -d IOS_DEVICE_ID
./tool/native_routes/run.sh -d ANDROID_DEVICE_ID
cd examples/native_routes
flutter pub get
dart run fuse_cli routes
flutter test
flutter test --dart-define=IOS=true
flutter test --platform chrome
flutter test --platform chrome --wasm
```

Para repetir a verificação de sincronização, use uma cópia do exemplo em um projeto Flutter com as plataformas criadas e outra com `fuse.yaml` e prebuild. Na primeira, aplique `dart run fuse_cli native setup --apply`. Na segunda, execute `dart run fuse_cli prebuild`. Adicione uma rota auxiliar SwiftUI e outra Compose. Compile com `flutter build ios --simulator` e `flutter build apk --debug`. Renomeie os dois arquivos e repita os builds. Remova-os e compile novamente. Confira `lib/routes.g.dart`, `ios/FuseModules/FuseModules.swift` e `android/app/src/main/kotlin/fuse_native/generated/FuseModules.kt` após cada etapa.

## Escopo dos arquivos Kotlin

O gerador atribui um package a cada arquivo Kotlin de `lib/app/` sem declaração de package. O nome deriva do caminho relativo ao app. A CLI usa esse mesmo nome na cópia de compilação, no registro da tela e nos contratos de `_components/`. Mover o arquivo altera o package. Adicionar outra tela ou editar o conteúdo mantém o nome. Use `_components/` para compartilhar auxiliares visíveis entre arquivos sem package.

O [teste de integração Android](../tool/native_routes/run.sh) declara `private data class UiState` e `private object Defaults` em duas telas e em um componente. As duas telas usam o auxiliar `sharedTitle` do componente e seus próprios valores padrão de `@FuseQuery`. O teste verifica a seleção de Recife e a volta à origem. Com packages explícitos, as regras de visibilidade e de colisão do Kotlin continuam valendo.

## Escopo dos arquivos Swift

Cada arquivo de rota, componente ou módulo tem uma cópia de compilação própria em `ios/FuseModules/`. O caminho relativo determina o nome da cópia. Arquivos como `(home)/index.swift` e `(search)/index.swift` podem declarar auxiliares `private` e `fileprivate` com o mesmo nome. Os tipos visíveis no módulo continuam sujeitos à verificação de colisões. O adaptador de uma tela com valor padrão de `@FuseQuery` fica junto da tela para acessar suas constantes privadas.

O teste de integração do iOS usa `Row`, `label()` e `defaultTitle` nas duas telas, com valores diferentes. O resultado esperado depende dos dois valores. Para projetos configurados com a versão que concatenava os fontes, execute `dart run fuse_cli native setup --apply` ou o prebuild novamente para declarar as dependências da fase de sincronização.

## Limites de implementação

- A sincronização usa os arquivos auxiliares do Xcode para cada arquitetura (`.SwiftFileList`, `.LinkFileList` e `-OutputFileMap.json`). A validação com o Xcode 27.2 cobre o simulador e o build Release sem assinatura.

- O gerador lê declarações de entrada e tipos de parâmetros por convenção. O compilador de cada plataforma valida o restante do código. Use declarações simples e mantenha os layouts em Dart.
- A [validação do Gradle](router-validation.md#integração-móvel) cobriu os dois modos de compilação Kotlin em debug. Não foi feita publicação nem validação em aparelhos físicos.
