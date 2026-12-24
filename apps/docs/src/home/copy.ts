import type { Lang } from '@/lib/i18n';

const en = {
  metaTitle: 'Fuse, native projects for Flutter from one config',
  metaDescription:
    'Fuse generates the ios and android folders of your Flutter app from fuse.yaml and Dart plugins.',
  hero: {
    title: 'Your native projects, written in one file.',
    text: 'Fuse generates the ios and android folders of your Flutter app from fuse.yaml and Dart plugins.',
    start: 'Get started',
    copy: 'Copy command',
    copied: 'Copied',
  },
  stage: {
    label: 'fuse.yaml and the iOS and Android home screens it produces',
    steps: [
      'Start with an ID for each platform.',
      'Add a name. Both launchers show it.',
      'Add one image. Fuse makes every icon size.',
      'Ask for the camera. iOS shows your words.',
      'Add a plugin. Now there is a widget too.',
    ],
    camera: 'Take a profile photo.',
    iosAlert: '“Streaks” Would Like to Access the Camera',
    androidAlert: 'Allow Streaks to take pictures and record video?',
    deny: 'Don’t Allow',
    allow: 'Allow',
    androidAllow: 'While using the app',
    androidDeny: 'Don’t allow',
    days: 'days in a row',
  },
  folders: {
    title: 'Delete the native folders. Fuse brings them back.',
    text: 'They are build output now. Upgrade Flutter, run prebuild, and start from the new templates with your settings already in place.',
    yours: 'You write',
    generated: 'Fuse generates',
    gone: 'Deleted. Your config still has everything.',
    remove: 'Delete the folders',
    build: 'Run prebuild',
  },
  widgets: {
    title: 'Home screen widgets, drawn in Flutter.',
    text: 'Write one Flutter widget. The app draws it for every size, in light and dark, each time you call update. Prefer SwiftUI or Glance on one platform? Point to that file instead.',
    slider: 'Days in a row',
    days: 'days in a row',
    link: 'Build a widget',
    small: 'Small, light',
    medium: 'Medium, dark',
  },
  native: {
    title: 'Swift and Kotlin, right next to your Dart.',
    text: 'Describe the interface once. Fuse generates the code between the three files, and the app does not compile if either side misses a function.',
    result: 'Then call it like any Dart class.',
    link: 'Write a native module',
  },
  plugins: {
    title: 'Change any native file with a Dart function.',
    text: 'A plugin edits the manifest, Info.plist, Gradle files or the Xcode project as data. Keep it in your app or share it on pub.dev.',
    before: 'Your plugin',
    after: 'The generated file',
    link: 'Create a plugin',
  },
  finish: {
    title: 'Try it on a new branch.',
    text: 'Fuse can import the IDs, names and icons your app already has.',
    start: 'Get started',
    adopt: 'Use it in an existing app',
    versions: 'Tested with Flutter 3.47 and 3.50. MIT license.',
  },
};

export type Copy = typeof en;

const pt: Copy = {
  metaTitle: 'Fuse, projetos nativos do Flutter a partir de uma configuração',
  metaDescription:
    'O Fuse gera as pastas ios e android do seu app Flutter a partir do fuse.yaml e de plugins em Dart.',
  hero: {
    title: 'Seus projetos nativos, escritos em um só arquivo.',
    text: 'O Fuse gera as pastas ios e android do seu app Flutter a partir do fuse.yaml e de plugins em Dart.',
    start: 'Começar',
    copy: 'Copiar comando',
    copied: 'Copiado',
  },
  stage: {
    label: 'O fuse.yaml e as telas de início do iOS e do Android que ele produz',
    steps: [
      'Comece com um ID para cada plataforma.',
      'Dê um nome. Ele aparece nos dois aparelhos.',
      'Escolha uma imagem. O Fuse cria todos os tamanhos do ícone.',
      'Peça a câmera. O iOS mostra o seu texto.',
      'Adicione um plugin. Agora tem widget também.',
    ],
    camera: 'Tire uma foto de perfil.',
    iosAlert: '“Streaks” Deseja Acessar a Câmera',
    androidAlert: 'Permitir que o Streaks tire fotos e grave vídeos?',
    deny: 'Não Permitir',
    allow: 'Permitir',
    androidAllow: 'Durante o uso do app',
    androidDeny: 'Não permitir',
    days: 'dias seguidos',
  },
  folders: {
    title: 'Apague as pastas nativas. O Fuse traz de volta.',
    text: 'Agora elas são só o resultado do build. Atualize o Flutter, rode o prebuild e parta dos modelos novos com as suas configurações já no lugar.',
    yours: 'Você escreve',
    generated: 'O Fuse gera',
    gone: 'Apagadas. Sua configuração continua com tudo.',
    remove: 'Apagar as pastas',
    build: 'Rodar o prebuild',
  },
  widgets: {
    title: 'Widgets da tela de início, desenhados em Flutter.',
    text: 'Escreva um widget Flutter. O app desenha em cada tamanho, no claro e no escuro, sempre que você chama update. Prefere SwiftUI ou Glance em uma das plataformas? Aponte para esse arquivo.',
    slider: 'Dias seguidos',
    days: 'dias seguidos',
    link: 'Criar um widget',
    small: 'Pequeno, claro',
    medium: 'Médio, escuro',
  },
  native: {
    title: 'Swift e Kotlin, ao lado do seu Dart.',
    text: 'Descreva a interface uma vez. O Fuse gera o código entre os três arquivos, e o app não compila se faltar uma função em um dos lados.',
    result: 'Depois é só chamar, como qualquer classe Dart.',
    link: 'Escrever um módulo nativo',
  },
  plugins: {
    title: 'Mude qualquer arquivo nativo com uma função Dart.',
    text: 'Um plugin edita o manifesto, o Info.plist, os arquivos Gradle ou o projeto do Xcode como dados. Deixe no seu app ou publique no pub.dev.',
    before: 'Seu plugin',
    after: 'O arquivo gerado',
    link: 'Criar um plugin',
  },
  finish: {
    title: 'Experimente em uma branch nova.',
    text: 'O Fuse importa os IDs, nomes e ícones que o seu app já tem.',
    start: 'Começar',
    adopt: 'Usar em um app existente',
    versions: 'Testado com Flutter 3.47 e 3.50. Licença MIT.',
  },
};

export const copy: Record<Lang, Copy> = { en, pt };
