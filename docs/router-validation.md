# Validação do Fuse Router

Esta página associa a [especificação da primeira versão](router-spec.md) aos testes executados no checkout. O [guia do pacote](../packages/fuse_router/README.md) e o [exemplo](../examples/router) mostram a API disponível. A validação local usou Flutter 3.50.3 e Dart 3.14.3.

## Como reproduzir

Na raiz do repositório, execute os comandos abaixo. O teste web requer Node, npm e Google Chrome. Ele instala o Playwright Core em um diretório temporário, compila o app em release e atende as requisições do navegador com os arquivos da compilação.

```sh
dart pub get
dart format --output=none --set-exit-if-changed packages
dart analyze --fatal-infos
./tool/test.sh
./tool/test_router_generation.sh
./tool/test_router_web.sh
(cd packages/fuse_router && flutter test --platform chrome)
(cd packages/fuse_router && flutter test --platform chrome --wasm)
(cd examples/router && flutter pub get && dart run fuse_router_generator && flutter test)
```

## Critérios e resultados

| Critério | Verificação |
| --- | --- |
| A01 | Os [testes do gerador](../packages/fuse_router_generator/test/generator_test.dart) cobrem seleção, anotação, conflito entre parâmetros e colisão com index. Inverter a ordem de entrada mantém o resultado. |
| A02 | O [teste de integração](../tool/test_router_generation.sh) compara os arquivos gerados após criação, renomeação e exclusão em dois apps temporários. O app da CLI dispensa build_runner. Em execuções separadas, as duas modalidades de watch acompanharam as mudanças, e o conflito entre `[id]` e `[name]` produziu o mesmo aviso. |
| A03 | A análise do projeto temporário rejeitou `Routes.profile()` sem id. O gerador rejeitou parâmetros inválidos. Os [testes do app](../examples/router/test/router_test.dart) verificam a URL produzida e a codificação dos valores. |
| A04 | Os [testes de inicialização](../packages/fuse_router/test/hosts_test.dart) exercitam os três hosts Flutter, FuseApp, escolha de estilo, configuração global e instâncias isoladas. |
| A05 | Os [testes de resolução](../packages/fuse_router/test/router_test.dart) verificam prioridade e catch-all. Os testes de inicialização diferenciam o fallback de URL desconhecida de uma exceção no construtor da tela. |
| A06 | Os testes de resolução, o exemplo gerado e o teste em Chrome cobrem grupos separados e expandidos, seleção explícita, seleção pela aba e URL compartilhada. |
| A07 | O exemplo confirma zeros à esquerda, query repetida, colisão e valor padrão. Os [testes de operações](../packages/fuse_router/test/operations_test.dart) exercitam a rejeição atômica de uma mudança inválida. |
| A08 | Os testes de inicialização, operações e [ciclo de vida](../packages/fuse_router/test/lifecycle_test.dart) exercitam layouts aninhados, ordem, botão oculto, href concreto, parâmetros herdados e ausência de index. |
| A09 | Os testes observam a primeira visita, retenção do formulário e da rolagem, retorno entre abas e o limite de descarte de um modal com três etapas. |
| A10 | Os testes exercitam duas instâncias com formulários distintos, reutilização, substituição, remoção parcial de query, dismissTo e resultado tipado inclusive em um navegador filho. |
| A11 | Os testes registram início e limpeza nos dois modos de atividade, dependências, modais, diálogo, folha, SnackBar e gestos interativos de iOS e Android. |
| A12 | Os testes verificam todas as operações de remoção múltipla, substituição e mudança de caminho sob PopScope, preservação do resultado pendente e retorno na raiz. |
| A13–A14 | Os testes cobrem espera inicial, redirecionamento, revalidação, troca de conta, revogação sob uma tela pública, aba inativa e histórico antigo. |
| A15 | O teste usa `restartAndRestore` do Flutter, inclusive com uma nova instância do roteador e um link diferente na inicialização. Também verifica a identidade salva durante uma autorização pendente e a tela de fundo de um modal via anchor. |
| A16 | Os testes em simulador e emulador estão detalhados abaixo. |
| A17 | O [teste em Chrome](../examples/router/tool/history.cjs) confirma entrada direta, recarga, Voltar e Avançar em grupos distintos com a mesma URL, tamanho do histórico após replace e revalidação após logout. |

## Integração móvel

Foram usados um simulador de iPhone 18 Pro e um emulador Pixel 10a. O primeiro app temporário usou os projetos nativos do Flutter e registro padrão do plugin. O segundo usou `fuse prebuild` com `scheme: fuseroutercheck`. Os dois compilaram para iOS Simulator e Android em debug.

1. No exemplo, abrir o perfil a partir de Home. Conferir a toolbar do sistema e o botão Posts. Alternar para Search e verificar o grupo da instância aberta a partir da busca.
2. Abrir `fuseroutercheck:///profile/109` com o app em execução e `fuseroutercheck:///profile/207` ao reiniciar. Nos dois sistemas o número mostrado correspondeu ao link.
3. Usar o gesto da borda para fechar o perfil. No app de teste com `PopScope`, o formulário permaneceu aberto quando bloqueado. No Android o callback de tentativa de saída foi chamado. Com o bloqueio desativado, voltar parcialmente e cancelar preservou a tela. Os testes de widgets verificam os eventos de foco e a fase interativa do Voltar preditivo.
4. Para repetir a verificação dos controles Flutter, usar `Tabs` no lugar de `NativeTabs` e uma barra de `Stack` com `headerShown: true`. A suíte de widgets e o app web exercitam os controles Flutter.

O [plugin Android](../packages/fuse_router/android/build.gradle) segue o [guia de migração do Flutter para autores de plugins](https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-plugin-authors). No projeto com prebuild, Flutter 3.50.3 e AGP 9.3.1, os builds de APK debug passaram com `android.builtInKotlin=false` e `true`, sem o aviso de migração do `fuse_router`. O `javap` confirmou bytecode JVM 17 nos dois modos.

## Limites da validação

- A restauração foi simulada pelo mecanismo de testes do Flutter. Não houve encerramento do processo pelo sistema operacional em aparelho físico.
- Os links móveis usaram esquemas próprios. Universal Links e App Links com domínio HTTPS verificado dependem do domínio e das credenciais de assinatura do app.
- Desktop continua experimental. As funcionalidades de servidor estão fora desta versão.
