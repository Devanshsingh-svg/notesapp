class AppStrings {
  final String lang;
  const AppStrings(this.lang);

  static const List<(String, String)> supportedLanguages = [
    ('en', 'English'),
    ('es', 'Español'),
    ('fr', 'Français'),
    ('de', 'Deutsch'),
    ('ja', '日本語'),
  ];

  String get recentNotes => switch (lang) {
        'es' => 'Notas Recientes',
        'fr' => 'Notes Récentes',
        'de' => 'Zuletzt',
        'ja' => '最近のノート',
        _ => 'Recent Notes',
      };

  String get folders => switch (lang) {
        'es' => 'Carpetas',
        'fr' => 'Dossiers',
        'de' => 'Ordner',
        'ja' => 'フォルダ',
        _ => 'Folders',
      };

  String get templates => switch (lang) {
        'es' => 'Plantillas',
        'fr' => 'Modèles',
        'de' => 'Vorlagen',
        'ja' => 'テンプレート',
        _ => 'Templates',
      };

  String get trash => switch (lang) {
        'es' => 'Papelera',
        'fr' => 'Corbeille',
        'de' => 'Papierkorb',
        'ja' => 'ゴミ箱',
        _ => 'Trash',
      };

  String get quickNote => switch (lang) {
        'es' => 'Nota Rápida',
        'fr' => 'Note Rapide',
        'de' => 'Schnellnotiz',
        'ja' => 'クイックノート',
        _ => 'Quick Note',
      };

  String get newNotebook => switch (lang) {
        'es' => 'Nuevo Cuaderno',
        'fr' => 'Nouveau Cahier',
        'de' => 'Neues Notizbuch',
        'ja' => '新規ノート',
        _ => 'New Notebook',
      };

  String get settings => switch (lang) {
        'es' => 'Ajustes',
        'fr' => 'Paramètres',
        'de' => 'Einstellungen',
        'ja' => '設定',
        _ => 'Settings',
      };

  String get importFile => switch (lang) {
        'es' => 'Importar PDF / .cnote',
        'fr' => 'Importer PDF / .cnote',
        'de' => 'PDF / .cnote importieren',
        'ja' => 'PDF / .cnote を読み込む',
        _ => 'Import PDF / .cnote',
      };

  String get flashcards => switch (lang) {
        'es' => 'Tarjetas de Estudio',
        'fr' => 'Cartes Mémo',
        'de' => 'Lernkarten',
        'ja' => 'フラッシュカード',
        _ => 'Flashcards',
      };
}
