import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/pet_library.dart';
import 'package:dsh_app/workshop/workshop_client.dart';
import 'package:dsh_app/workshop/workshop_models.dart';
import 'package:dsh_app/workshop/workshop_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../update/support.dart' show fileRoute;
import 'support.dart';

void main() {
  test('a pet download installs through the real local package adapter', () async {
    final temp = Directory.systemTemp.createTempSync('workshop-pet-slot');
    addTearDown(() => temp.deleteSync(recursive: true));
    final pets = PetLibrary(() async => Directory('${temp.path}/pets'));
    final archive = workshopZip(temp, {
      'pack.json': utf8.encode(jsonEncode(workshopPet())), 'idle.png': workshopPng(),
    });
    final bytes = archive.readAsBytesSync();
    final entry = WorkshopEntry.fromJson(workshopEntryJson(metadata: workshopMeta(bytes: bytes)));
    final http = FakeWorkshopHttp((_, url, headers, _) => url.path.endsWith('.json')
      ? workshopJsonResponse(workshopCatalogJson(entries: [entry.toJson()]))
      : fileRoute(bytes)(url, headers));
    final client = WorkshopClient(origin: workshopTestOrigin,
      cacheFile: File('${temp.path}/catalog.json'), http: http);
    addTearDown(client.close);
    final repository = WorkshopRepository(client: client, packages: LocalWorkshopPackages(pets: pets),
      downloadDirectory: Directory('${temp.path}/downloads'), appVersion: '1.0.0',
      freeBytes: () async => null);
    final result = await repository.install(entry);
    expect(result.localId, 'user-cat');
    expect((await pets.workshopReceipt('user-cat'))!.same(result.receipt), isTrue);
    expect(http.requests.where((r) => r.url.path == entry.metadata.archivePath), hasLength(1));
  });
}
