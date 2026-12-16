/// Where a game comes from; decides how it is launched and labelled.
enum Store {
  steam('Steam'),
  epic('Epic Games'),
  gog('GOG'),
  amazon('Amazon Games'),
  xbox('Xbox'),
  ea('EA'),
  ubisoft('Ubisoft'),
  battlenet('Battle.net'),
  playstation('PlayStation (PS5)'),
  emulated('Emulators'),
  other('Other');

  final String label;
  const Store(this.label);

  static Store? byName(String name) =>
      Store.values.where((s) => s.name == name).firstOrNull;
}
