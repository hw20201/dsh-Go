// Synthetic Bot chat capabilities and attachment picker shared by behavior and
// screenshot fixtures. No request reaches a running host.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/state/attachments.dart';

import 'support.dart';

class BotFeaturePicker implements AttachmentPicker {
  BotFeaturePicker({this.files});
  Future<PickedAttachments>? files;
  final image = DraftAttachment.sniff('diagram.png', base64Decode(tinyPhoto.split(',').last));
  final document = DraftAttachment.sniff('notes.txt', Uint8List.fromList(utf8.encode('fixture notes')));

  @override
  Future<List<DraftAttachment>> pickImages({required int limit}) async => [image];
  @override
  Future<DraftAttachment?> takePhoto() async => image;
  @override
  Future<PickedAttachments> pickFiles({int limit = maxAttachments, int heldBytes = 0}) async =>
      files == null ? PickedAttachments([image, document]) : await files!;
  @override
  Future<String?> pickTextFile({int maxBytes = 64 * 1024}) async => null;
}

Map<String, Object?> botFeatureTeam() {
  final data = sampleTeam(working: false);
  data['permissions'] = {
    'defaultPreset': 'workspace-write',
    'options': [
      {'value': 'read-only', 'name': 'Read only', 'description': 'Read files without changing them.'},
      {'value': 'workspace-write', 'name': 'Workspace', 'description': 'Edit in the working directory.'},
      {'value': 'danger-full-access', 'name': 'Full access', 'description': 'Access outside the working directory.'},
    ],
  };
  (data['bots'] as List).firstWhere((bot) => bot['id'] == 'b2')['permission'] = 'workspace-write';
  (data['rooms'] as List).single['permission'] = 'workspace-write';
  (data['rooms'] as List).single['sessionId'] = 'room-own-part';
  return data;
}

FakeDsBotTransport botFeatureTransport({Map<String, Object?>? team}) {
  final data = team ?? botFeatureTeam();
  final fake = FakeDsBotTransport(team: data);
  fake.handlers['hello'] = (_) => {
    ...fake.helloAnswer(),
    'plugin': {'name': 'ds-bot', 'version': '0.4.7'},
    'capabilities': [...fake.helloAnswer()['capabilities'] as List, 'send-images', 'images', 'file-download'],
  };
  fake.handlers['state'] = (_) => data;
  var receipt = 0;
  fake.handlers['stage-image'] = (_) => {'id': 'photo-${++receipt}'};
  fake.handlers['stage-file'] = (_) => {'id': 'file-${++receipt}'};
  fake.handlers['update-bot'] = (payload) {
    (data['bots'] as List).firstWhere((bot) => bot['id'] == payload['id'])['permission'] = payload['permission'];
    return true;
  };
  fake.handlers['update-room'] = (payload) {
    final room = (data['rooms'] as List).firstWhere((room) => room['id'] == payload['id']) as Map;
    // The host removes its override on null. Match that behavior, including
    // fixtures whose nested map inferred a non-nullable value type.
    if (payload['permission'] == null) {
      room.remove('permission');
    } else {
      room['permission'] = payload['permission'];
    }
    return true;
  };
  fake.handlers['image'] = (_) => {'mime': 'image/png', 'data': tinyPhoto.split(',').last};
  fake.handlers['file-download'] = (_) => {'name': 'notes.txt', 'mime': 'text/plain', 'size': 5, 'bytes': 'SGVsbG8='};
  return fake;
}
