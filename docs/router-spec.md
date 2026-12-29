# Fuse Router — especificação da primeira versão

**Desenho aprovado em 29/12/2026 · Q68 · [Implementação e evidências de validação](router-validation.md)**

O `fuse_router` transforma arquivos Dart em rotas e gerencia a navegação com motor próprio sobre `Router` e `Navigator` do Flutter, sem depender de `go_router`. A primeira versão inclui navegação web e controles nativos reais no iOS e no Android.

As decisões Q1 a Q67 abaixo prevalecem sobre o [Expo Router do SDK 58](https://docs.expo.dev/versions/v58.0.0/sdk/router/). Para os demais comportamentos aplicáveis, vale o contrato dessa versão do Expo. As páginas temáticas vinculadas ao longo do texto ajudam a localizar cada comportamento. Mudanças posteriores no Expo exigem avaliação separada. A [pesquisa inicial](router-research.md) registra experimentos e alternativas anteriores à escolha do motor próprio.

Os exemplos ilustram o contrato de API. O [guia do pacote](../packages/fuse_router/README.md) mostra como inicializar o roteador e usar o gerador. Os [critérios de aceitação](#criterios) orientam a validação.

A [especificação de rotas SwiftUI e Compose](router-native-spec.md) descreve uma extensão planejada com o `fuse_native`. Ela tem numeração própria e critérios de aceitação separados.

## 1. Escopo e distribuição

| Plataforma | Suporte na primeira versão | Controles e integração |
| --- | --- | --- |
| iOS | Oficial | Flutter adaptativo, abas e barras de ferramentas nativas em Swift, gesto de voltar e Universal Links |
| Android | Oficial | Flutter adaptativo, abas e barras de ferramentas nativas em Kotlin, Voltar preditivo e App Links |
| Web | Oficial | Navegação no cliente, URLs públicas, links diretos, recarregamento e histórico do navegador |
| macOS, Windows e Linux | Experimental | Widgets Flutter, com o estilo padrão definido na Q59 |

- **Q1.** Preservar as convenções de arquivos, o comportamento, os nomes e a estrutura da API do Expo sempre que o Dart permitir.
- **Q2.** Usar `import 'package:fuse_router/fuse_router.dart' as fuse;` nos exemplos. O prefixo é escolha do app. Assim, `fuse.Stack` e o `Stack` do Flutter podem coexistir.
- **Q63.** Entregar a navegação web completa no cliente. API Routes, middleware e loaders de servidor, SSR e SSG pertencem a uma etapa separada. A hospedagem precisa encaminhar as URLs do app para a entrada do Flutter Web.
- **Q64.** Entregar [abas nativas](https://docs.expo.dev/router/advanced/native-tabs/) e barras de ferramentas do sistema nas duas plataformas móveis desde a primeira versão, além das variantes Flutter. Um widget com aparência nativa, sozinho, não atende a esse requisito.
- **Q65.** Incluir a integração nativa no próprio `fuse_router`. Uma dependência de execução dá acesso aos dois tipos de controle, sem exigir um segundo pacote público de controles nativos.
- **Q66.** Usar o registro padrão de plugins Flutter. Apps que mantêm `ios/` e `android/` manualmente podem usar o pacote. O prebuild é opcional. Quem usa o Fuse pode aproveitar a [configuração de links](../apps/docs/content/docs/configuration/index.pt.mdx), incluindo `scheme`, `android.intentFilters` e `ios.associatedDomains`. A associação dos domínios continua a cargo do app e do site.
- **Q67.** Validar oficialmente iOS, Android e web. Desktop permanece experimental, mesmo quando o estilo adaptativo funciona nessas plataformas.

## 2. Inicialização e geração

O gerador transforma a árvore de arquivos em um manifesto de rotas, referências aos widgets e funções para construir URLs. O motor lê esse manifesto, resolve o destino e mantém as pilhas. A camada Flutter apresenta as páginas e sincroniza as mudanças com a plataforma por meio de [RouterConfig](https://api.flutter.dev/flutter/widgets/RouterConfig-class.html).

```dart
import 'package:flutter/material.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;
import 'routes.g.dart';

void main() => runApp(MaterialApp.router(routerConfig: fuseRouter));

void openProfile() {
  fuse.router.push(Routes.profile(id: '42'));
}
```

- **Q55.** A CLI gera as rotas automaticamente durante o desenvolvimento. Um `Builder` opcional usa o mesmo gerador para projetos com [build_runner watch](https://dart.dev/tools/build_runner). Criar, renomear ou remover rotas deve atualizar os dois fluxos de forma equivalente, sem prebuild. Quem usa apenas a CLI dispensa `build_runner`.
- **Q56.** Funções como `Routes.profile(id: '42')` retornam `String`, exigem argumentos tipados em compilação e codificam os valores na URL. `fuse.router.push('/profile/42')` continua válido, com resolução em execução.
- **Q58.** O arquivo gerado exporta `fuseRouter` pronto para `MaterialApp.router`, `CupertinoApp.router` e `WidgetsApp.router`. Projetos novos também podem usar `fuse.FuseApp`.
- **Q59.** `fuse.FuseApp()` adapta barras, abas e transições do roteador a Cupertino no iOS e macOS e a Material nas demais plataformas. `fuse.FuseApp.material()` e `fuse.FuseApp.cupertino()` fixam o estilo. Os widgets escritos pelo app conservam seu tipo. A escolha de estilo é independente do uso de controles nativos reais.
- **Q60.** `fuse.router` aponta sempre para a instância principal gerada. `fuse.useRouter(context)` usa o roteador mais próximo. `createFuseRouter()` cria uma instância isolada para testes e módulos. Montar ou descartar essa instância deixa a referência global intacta.

## 3. Descoberta, caminhos e grupos

Exemplo de árvore em `lib/app/`, seguindo a [notação do Expo](https://docs.expo.dev/router/basics/notation/).

```text
lib/app/
├── _layout.dart
├── (home)/index.dart
├── (search)/search.dart
├── (home,search)/profile/[id].dart
├── docs/
│   ├── index.dart
│   ├── new.dart
│   ├── [id].dart
│   └── [...slug].dart
└── +not-found.dart
```

- **Q3.** Inferir o único widget público candidato declarado no arquivo. Ignorar auxiliares privados. Havendo mais de um candidato, exigir `@fuse.Route()` em exatamente um deles e diagnosticar a ambiguidade caso contrário. Essa escolha ocorre dentro do arquivo. A Q14 trata de conflitos entre arquivos.
- **Q11.** Se o construtor receber o valor de `[...slug]`, exigir `List<String>` e preservar a ordem dos segmentos. Em `/docs/flutter/router`, recebe `['flutter', 'router']`.
- **Q12.** O catch-all exige um ou mais segmentos. `/docs` corresponde a `docs/index.dart`. Sem rota compatível, aplica-se `+not-found.dart`.
- **Q13.** Considerar somente correspondências completas. Comparar os segmentos da esquerda para a direita e decidir na primeira diferença, com prioridade para literal, depois dinâmico e por último catch-all. Na árvore acima, `/docs/new`, `/docs/42` e `/docs/a/b` abrem, respectivamente, `new.dart`, `[id].dart` e `[...slug].dart`.
- **Q14.** Em empate no mesmo grupo, gerar um aviso com os arquivos envolvidos e o vencedor, escolher o primeiro caminho de arquivo em ordem alfabética e continuar a geração. Vale para `users/[id].dart` e `users/[name].dart`, assim como para `users.dart` e `users/index.dart`. O resultado independe da ordem de leitura do sistema de arquivos.
- **Q15.** Para [rotas compartilhadas](https://docs.expo.dev/router/advanced/shared-routes/), priorizar o grupo explícito, depois o grupo ativo compatível e por fim o primeiro grupo em ordem alfabética. `/(search)/profile/42` seleciona Busca mesmo a partir de Início. A URL pública é `/profile/42`. Sem contexto anterior, entre `(home)` e `(search)`, vence `(home)`.
- **Q16.** Expandir `(home,search)` em registros nos dois grupos. Cada grupo mantém suas instâncias e sua pilha. Compartilhar um arquivo entre grupos não gera o aviso da Q14.

O motor distingue a **URL pública**, o **destino** (grupo, rota e valores do caminho) e a **instância** (uma entrada específica da pilha). Duas abas podem mostrar a mesma URL. Dois `push` do mesmo destino podem manter estados locais diferentes.

## 4. Parâmetros

```dart
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({
    super.key,
    required this.id,
    @fuse.Query() this.tab = 'overview',
  });

  final String id;
  final String tab;

  @override
  Widget build(BuildContext context) {
    final params = fuse.useLocalSearchParams(context);
    final tags = params.getAll('tag');
    return Text('$id / $tab / ${tags.join(', ')}');
  }
}
```

- **Q4.** Expor o caminho pelo contexto e injetá-lo automaticamente em um argumento homônimo do construtor, se declarado. A tela pode usar ambos.
- **Q5.** Manter os valores textuais nas duas formas. Em `/profile/0042`, `id` é `'0042'`. A tela decide se deve converter e validar. O gerador não infere conversão para números ou booleanos.
- **Q6.** Injetar chaves de consulta no construtor somente com `@fuse.Query()`. A leitura pelo contexto dispensa a anotação.
- **Q7.** Toda query injetada precisa aceitar ausência por tipo anulável ou valor padrão. Rejeitar na geração uma query não anulável sem padrão. Quando a chave faltar, respeitar o padrão do construtor.
- **Q8.** Para `?tag=dart&tag=flutter`, o argumento escalar recebe `'dart'` e o argumento de lista recebe `['dart', 'flutter']`, na ordem da URL.
- **Q9.** `params['tag']` retorna `String?` com o primeiro valor ou `null`. `params.getAll('tag')` retorna `List<String>` com todos ou `[]`. A mesma regra de leitura vale para os segmentos de um catch-all.
- **Q10.** Em `/profile/42?id=99`, `params['id']` e `params.path['id']` retornam `'42'`, `params.getAll('id')` retorna `['42']` e `params.query['id']` retorna `'99'`.

Conforme os [parâmetros locais e globais do Expo](https://docs.expo.dev/router/reference/url-parameters/), uma instância mantida na pilha conserva seus parâmetros locais. Os globais acompanham a URL ativa.

## 5. Layouts, abas e Voltar

- **Q17.** Um `_layout.dart` personalizado posiciona a tela filha com `fuse.Slot()`, por exemplo em `Scaffold(body: fuse.Slot())`. `fuse.Stack()`, `fuse.Tabs()` e `fuse.Drawer()` gerenciam os filhos sem um `Slot` adicional.
- **Q18.** Uma declaração de tela em `Stack` personaliza opções. As rotas descobertas e omitidas da lista continuam disponíveis com os padrões.
- **Q19.** Exibir por padrão as abas filhas diretas. `href: null` oculta o botão intencionalmente e mantém a rota acessível por link.
- **Q20.** Se uma aba dinâmica precisar de um parâmetro indisponível e o layout omitir `href`, ocultar o botão e avisar em desenvolvimento. `href: null` silencia o aviso. Um destino concreto válido, como `/profile/42`, permite mostrar o botão.
- **Q21.** Ordenar primeiro os botões declarados, na ordem do layout. Entre os automáticos, colocar `index` primeiro e ordenar os demais alfabeticamente.
- **Q22.** Sem destino específico, abrir `index` mesmo que o botão esteja em terceiro lugar. Na ausência de `index`, usar a primeira aba visível com destino válido. Um link para outra aba tem prioridade.
- **Q23.** Tocar novamente na aba ativa volta à raiz da pilha dessa aba. Na raiz, a navegação permanece igual. As outras pilhas ficam intactas.
- **Q24.** O Voltar do Android na raiz de outra aba retorna por padrão à aba inicial (`initialRoute`). Na raiz da inicial, encaminhar o comando ao navegador pai.
- **Q25.** Ao retornar à aba inicial, restaurar sua última tela. Em Início → Artigo, seguido de troca para Busca, os comandos Voltar levam a Artigo, depois Início e só então ao pai.
- **Q26.** Construir cada aba na primeira visita e mantê-la montada enquanto o layout existir, preservando rolagem e formulários. A remoção por perda de acesso ou mudança de identidade prevalece sobre essa retenção.

## 6. Foco e ciclo de vida

```dart
fuse.useFocusEffect(
  context,
  () {
    final subscription = listenToUser(userId);
    return subscription.cancel;
  },
  dependencies: [userId],
  onlyWhenAppActive: true,
);
```

- **Q27.** Oferecer `useFocusEffect` sem exigir `flutter_hooks`. Executar o efeito ao ganhar foco e a limpeza fornecida pelo app ao perder foco ou desmontar. Uma troca de aba ou uma nova tela empilhada retira o foco. Nunca limpar duas vezes a mesma execução.
- **Q28.** Um rebuild comum preserva o efeito. Em foco, mudar uma dependência declarada executa a limpeza anterior antes de reiniciar. Sem dependências, acompanhar somente o ciclo de foco aplicável.
- **Q29.** Por padrão, observar o foco da navegação. `onlyWhenAppActive: true` acrescenta a condição de atividade do app.
- **Q30.** Com essa opção, exigir simultaneamente foco e `AppLifecycleState.resumed`. Limpar ao entrar em `inactive`. Passar por `hidden`, `paused` ou `detached` sem retomar não repete a limpeza. Retomar somente se a tela ainda tiver foco.
- **Q31.** Toda rota modal do Fuse assume o foco, inclusive um modal transparente ou uma folha inferior. A tela de fundo pode continuar montada.
- **Q32.** Observar também `showDialog()` e `showModalBottomSheet()` em navegadores gerenciados pelo Fuse. Eles retiram o foco sem alterar a URL ou o manifesto. Um `SnackBar` preserva o foco.
- **Q33.** Durante um gesto interativo de Voltar, a tela de origem mantém o foco até a confirmação. Cancelar o gesto não dispara limpeza nem reinício. Confirmar transfere o foco uma vez.

## 7. Operações sobre a pilha

| Decisão | Operação | Resultado esperado |
| --- | --- | --- |
| **Q34** | `push` e `navigate` | `push` cria sempre outra instância. `navigate` volta à instância correspondente mais próxima na pilha ativa, removendo as telas acima dela. Se não encontrar, abre uma nova. |
| **Q35** | Identidade em `navigate` | Comparar grupo, rota e valores do caminho. Trocar `/profile/42?tab=posts` por `/profile/42?tab=likes` preserva a instância e atualiza a consulta. `/profile/99` é outro destino. |
| **Q36** | `navigate` e `setParams` | `navigate` substitui a query inteira. `setParams` altera apenas as chaves fornecidas. Em `/search?q=dart&page=3`, navegar para `/search?q=flutter` remove `page`. Atualizar só `q` via `setParams` mantém `page=3`. |
| **Q37** | `setParams` no caminho | Alterar `id` de `42` para `99` recria a tela no lugar, preserva a query não alterada e mantém o tamanho da pilha. |
| **Q38** | Remoção de query | `{'page': null}` remove a chave. `{'page': ''}` mantém `page=`. |
| **Q39** | Validação de `setParams` | Lançar `ArgumentError` antes de aplicar qualquer mudança se um segmento obrigatório ficar inválido. Isso inclui `null`, string vazia em `[id]` e lista vazia em `[...slug]`. A instância, a pilha e a URL inteira permanecem intactas. |
| **Q40** | `replace` | Criar uma nova instância no lugar do topo mesmo com URL idêntica. |
| **Q41** | `dismissTo` | Voltar à instância correspondente mais próxima da pilha ativa. Se o destino estiver ausente, aplicar `replace`. |
| **Q42** | `dismissAll()` | Voltar à raiz da pilha ativa mais interna. Na raiz, não há mudança. Um modal que contém essa pilha permanece aberto. |
| **Q43** | `dismiss(n)` | Fechar no máximo as telas acima da raiz dessa pilha. Descartar a contagem excedente, sem propagá-la ao pai. |
| **Q44** | `back()` | Pode subir aos navegadores pais. Sem histórico interno, retornar `false` e manter o app aberto. O Voltar do Android pode então seguir o comportamento do sistema. |
| **Q57** | `push<T>()` e `back(result: ...)` | `push<T>()` retorna `Future<T?>`. Ao fechar a instância, entregar o resultado informado ou `null` se não houver seleção. O chamador pode ignorar o futuro. |

```dart
// Na tela de origem
final cidade = await fuse.router.push<String>('/cidades');

// Na tela de seleção, ao confirmar
fuse.router.back(result: 'Fortaleza');
```

### Bloqueios de saída

O retorno de `back()` indica se o comando foi tratado. O resultado entregue ao futuro de `push<T>()` é um valor distinto. [PopScope](https://api.flutter.dev/flutter/widgets/PopScope-class.html) sinaliza o bloqueio ao Flutter. O Fuse também deve verificar esse bloqueio em operações próprias que removem ou recriam instâncias.

- **Q45.** Com `canPop: false`, consumir o Voltar, retornar `true` e preservar a tela e o pai. Permitir que o formulário trate a tentativa de saída pelo callback do Flutter. Enquanto a tela permanecer aberta, o futuro da seleção continua pendente.
- **Q46.** Em `dismiss(n)`, `dismissAll`, `dismissTo` ou `navigate` que volte na pilha, remover as telas de cima até a primeira que bloquear a saída. Em Início → Formulário bloqueado → Prévia, fechar Prévia e parar em Formulário.
- **Q47.** Bloquear também `replace` e uma mudança de caminho por `setParams` que recrie a tela, inclusive o `replace` usado pela Q41. Permitir uma atualização exclusiva da query que preserve a instância.

## 8. Acesso, sessão e restauração

As [proteções de rota](https://docs.expo.dev/router/advanced/protected/) controlam a navegação no cliente. O serviço que fornece os dados continua responsável por autorizar o acesso. O [anchor](https://docs.expo.dev/router/advanced/router-settings/) é a tela de referência do layout, usada, por exemplo, para montar a pilha atrás de um modal aberto por link.

| Decisão | Situação | Resposta do roteador |
| --- | --- | --- |
| **Q48** | Acesso revogado | Remover todas as instâncias protegidas afetadas, inclusive em abas inativas e sob telas públicas, mesmo com `canPop: false`. Não aguardar confirmação. Revalidar qualquer tentativa de reabertura pelo histórico. |
| **Q49** | A tela ativa perdeu acesso, sem `redirectTo` | Mostrar a tela permitida mais próxima abaixo dela. Sem uma, tentar o `anchor` permitido e depois a primeira rota permitida. |
| **Q50** | Tentativa interna já negada, sem `redirectTo` | Preservar tela, URL e histórico. |
| **Q51** | Abertura inicial por link negado, sem `redirectTo` | Usar o `anchor` permitido ou a primeira rota permitida. Substituir a URL pelo destino exibido, sem inserir a tela privada na pilha. |
| **Q52** | Acesso inicial `pending` | Preservar o destino e exibir uma espera configurável, sem montar a tela privada. Com `allowed`, abrir o destino. Com `denied`, aplicar o redirecionamento ou a regra de negativa correspondente. |
| **Q53** | Uma tela autorizada volta a `pending` | Ocultar a tela, bloquear interações, suspender o foco e limpar o efeito. Manter o estado em memória durante a verificação. Restaurar ao confirmar a mesma identidade ou remover ao negar. |
| **Q54** | Mudou a `sessionKey` opcional | Descartar as pilhas e o estado das áreas protegidas da identidade anterior, mesmo se a nova conta ou espaço de trabalho possuir a mesma permissão. |

Quando houver `redirectTo`, respeitar o destino explícito conforme o Expo. As regras de revogação e troca de identidade prevalecem sobre os bloqueios de saída, a retenção de abas e a restauração. Se apenas uma tela inferior perdeu acesso e o topo continua permitido, o topo permanece visível.

- **Q61.** Com `restorationScopeId` habilitado, restaurar a aba ativa e as pilhas de todas as abas, incluindo caminhos e parâmetros. Antes de exibir uma tela privada, revalidar as proteções e a identidade quando houver `sessionKey`. A restauração do conteúdo interno dos widgets é responsabilidade do app. Ver [RouterDelegate](https://api.flutter.dev/flutter/widgets/RouterDelegate-class.html).
- **Q62.** Se o sistema também entregar um novo deep link, ele define a tela visível e reconstrói apenas a pilha de destino. Preservar as outras pilhas salvas ainda válidas. O link também passa pelas proteções de acesso.

### URL pública e histórico web

Um link público sem contexto usa a Q15. Ao navegar pelo histórico, uma entrada com estado de grupo pode restaurar o grupo correto mesmo quando a URL pública é idêntica à de outra entrada. O motor deve distinguir criar uma entrada de substituir a atual. O Flutter oferece [Router.navigate](https://api.flutter.dev/flutter/widgets/Router/navigate.html) e [Router.neglect](https://api.flutter.dev/flutter/widgets/Router/neglect.html) para controlar o histórico. Esses métodos do framework têm função diferente de `fuse.router.navigate`.

Remover uma rota das pilhas do app não garante a remoção de entradas antigas do histórico do navegador. Ao receber uma delas, validar acesso e identidade de novo antes de montar a tela. Links diretos, recarregamento e Voltar/Avançar devem funcionar em um navegador real.

<a id="criterios"></a>

## 9. Critérios de aceitação

Cada cenário indica as decisões que verifica. Os exemplos anteriores também definem resultados esperados. A confirmação do desenho não equivale à aprovação dos testes.

### Geração e integração

- [ ] **A01 · Descoberta** (Q3, Q14). Gerar uma tela pública com auxiliar privado sem anotações. Com duas candidatas, obter um diagnóstico até marcar uma com `@fuse.Route()`. Confirmar separadamente que duas rotas empatadas no mesmo grupo apenas avisam e elegem a mesma vencedora em execuções com arquivos descobertos em ordens diferentes.
- [ ] **A02 · Ferramentas** (Q55). Criar, renomear e excluir arquivos pelo fluxo da CLI e pelo `Builder`. Comparar manifestos, assinaturas e diagnósticos. Executar o fluxo da CLI sem `build_runner` e ambos sem regenerar projetos nativos.
- [ ] **A03 · Tipagem** (Q4–Q7, Q11, Q56). Compilar `Routes.profile(id: '42')` e obter a mesma URL da navegação textual. Verificar a codificação de espaços e caracteres reservados. Omitir um argumento obrigatório deve falhar na análise estática. Uma query obrigatória sem padrão e um catch-all declarado como `String` devem falhar na geração.
- [ ] **A04 · Apps hospedeiros** (Q1, Q2, Q58–Q60). Abrir o mesmo destino nos três construtores `.router` e em `FuseApp`, conferindo o estilo adaptativo e os dois estilos fixos. Montar duas instâncias isoladas e comprovar que o acesso contextual e o global afetam somente a pilha esperada.

### Motor, widgets e foco

- [ ] **A05 · Resolução** (Q12, Q13). Exercitar `/docs`, `/docs/new`, `/docs/42` e `/docs/a/b` na árvore de exemplo. Remover o índice e confirmar a ausência de correspondência para `/docs`. Testar uma URL desconhecida e uma falha ao construir uma tela como casos distintos, conforme o [tratamento de erros do Expo](https://docs.expo.dev/router/error-handling/).
- [ ] **A06 · Grupos** (Q15, Q16). Abrir o mesmo perfil por duas abas, indicação explícita de grupo e link sem contexto. Conferir URL, tela e estado independente. Repetir com diretórios separados e com `(home,search)`.
- [ ] **A07 · Parâmetros** (Q4–Q11, Q36–Q39). Conferir `/profile/0042?id=99&tag=a&tag=b` no construtor e no contexto. Validar zeros à esquerda, ordem, valor ausente, padrão, query sem anotação, chave vazia e colisão com caminho. Alterar `id` para `null` junto de uma query válida deve lançar `ArgumentError` sem alterar nada.
- [ ] **A08 · Layouts** (Q17–Q22). Verificar `Slot`, `Stack`, `Tabs` e `Drawer` aninhados. Com abas declaradas `search` e `profile` e automáticas `settings`, `index` e `favorites`, esperar essa ordem final de botões — `search`, `profile`, `index`, `favorites`, `settings` — com `index` ativa. Verificar a aba dinâmica sem destino, com `href: null` e com destino concreto.
- [ ] **A09 · Pilhas** (Q23–Q26, Q42, Q43). Contar construções iniciais e preservar um formulário e a rolagem ao alternar abas. Testar o segundo toque na aba ativa e a sequência de Voltar da Q25. Dentro de um modal com três etapas, confirmar que `dismiss(3)` e `dismissAll()` param na primeira etapa.
- [ ] **A10 · Instâncias e resultados** (Q34–Q37, Q40, Q41, Q57). Empilhar duas cópias do mesmo perfil. Conferir a reutilização da mais próxima por `navigate`, a recriação por `replace`, a alteração parcial de query e os dois caminhos de `dismissTo`. Aguardar uma seleção tipada e verificar o valor confirmado, o cancelamento com `null` e a tentativa bloqueada que deixa a seleção pendente.
- [ ] **A11 · Foco** (Q27–Q33). Registrar cada execução e limpeza. Variar rebuild, dependências, aba, modal do Fuse, diálogo Flutter, folha inferior, `SnackBar`, gesto cancelado e confirmado. Repetir o ciclo de atividade com e sem `onlyWhenAppActive`, sem efeitos duplicados.
- [ ] **A12 · Bloqueios** (Q44–Q47). Com um formulário bloqueado sob Prévia, repetir as operações da Q46 e verificar onde param. No formulário, tentar Voltar, substituir a tela, trocar o ID e alterar apenas a query. Na raiz sem bloqueio e sem histórico, verificar o retorno `false` de `back()`.

### Acesso e plataformas

- [ ] **A13 · Sessão** (Q49–Q54). Abrir um link privado com sessão pendente e observar que a tela privada ainda não foi construída. Cobrir autorização, negativa com e sem destino explícito, revalidação com a mesma conta e troca de conta. Confirmar que o estado de uma conta não reaparece para outra.
- [ ] **A14 · Logout** (Q45, Q48–Q50, Q54). Revogar o acesso com uma tela privada bloqueada sob uma pública e outra em uma aba inativa. Confirmar remoção de ambas, preservação da pública e impossibilidade de reabrir as privadas por Voltar, restauração ou histórico sem autorização.
- [ ] **A15 · Restauração** (Q52–Q54, Q61, Q62). Encerrar e restaurar o processo com várias abas e parâmetros. Conferir o destino e as pilhas com e sem um novo link. Repetir com identidade diferente e com um modal aberto por link que precise de uma tela de fundo definida por `anchor`.
- [ ] **A16 · iOS e Android** (Q1, Q24, Q33, Q59, Q64–Q67). Instalar um único pacote de execução em apps Flutter sem prebuild. Confirmar no sistema que as abas e toolbars nativas são controles reais, que refletem seleção e ações do motor e que os controles Flutter continuam disponíveis. Validar links com app aberto e fechado, gesto de voltar no iOS e Voltar preditivo no Android, incluindo cancelamento e bloqueio. Repetir a integração de links com o prebuild opcional.
- [ ] **A17 · Web** (Q15, Q40, Q48, Q63, Q67). Em navegador real, abrir URL direta, recarregar, compartilhar link, voltar e avançar entre grupos com URL idêntica. Confirmar que a barra de endereço omite o grupo, que `replace` não aumenta o histórico e que uma entrada privada antiga é revalidada após logout.

Os cenários de plataforma exigem validação no ambiente correspondente. Testes isolados de widgets complementam essa verificação. Os resultados de protótipos anteriores não contam como aprovação da primeira versão.
