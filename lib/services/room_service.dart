import 'dart:convert';
import 'dart:math';
import 'package:firebase_database/firebase_database.dart';
import 'package:http/http.dart' as http;

class RoomService {
  final DatabaseReference _roomsRef = FirebaseDatabase.instance.ref('rooms');

  /// Generates a unique 4-digit room code and initializes the room node in Firebase.
  Future<String> createRoom({
    required String hostId,
    required String hostLang,
  }) async {
    String roomCode = '';
    bool exists = true;

    while (exists) {
      roomCode = (1000 + Random().nextInt(9000)).toString();
      final snapshot = await _roomsRef.child(roomCode).get();
      exists = snapshot.exists;
    }

    await _roomsRef.child(roomCode).set({
      'createdAt': ServerValue.timestamp,
      'status': 'waiting',
      'participants': {
        hostId: {
          'role': 'host',
          'lang': hostLang,
          'joinedAt': ServerValue.timestamp,
        },
      },
    });

    return roomCode;
  }

  /// Validates that a 4-digit room exists and registers the joining guest.
  Future<bool> joinRoom({
    required String roomCode,
    required String guestId,
    required String guestLang,
  }) async {
    final roomRef = _roomsRef.child(roomCode);
    final snapshot = await roomRef.get();

    if (!snapshot.exists) {
      return false;
    }

    await roomRef.child('participants/$guestId').set({
      'role': 'guest',
      'lang': guestLang,
      'joinedAt': ServerValue.timestamp,
    });
    await roomRef.child('status').set('active');

    return true;
  }

  /// Stream of room metadata (participants, status, partner language).
  Stream<DatabaseEvent> watchRoom(String roomCode) {
    return _roomsRef.child(roomCode).onValue;
  }

  /// Stream of live caption entries pushed to `/rooms/<roomCode>/captions`.
  Stream<DatabaseEvent> watchCaptions(String roomCode) {
    return _roomsRef.child('$roomCode/captions').onChildAdded;
  }

  /// Sends a spoken caption line to Firebase so both participants receive it live.
  Future<void> sendCaption({
    required String roomCode,
    required String senderId,
    required String senderLang,
    required String originalText,
  }) async {
    final trimmed = originalText.trim();
    if (trimmed.isEmpty) return;

    await _roomsRef.child('$roomCode/captions').push().set({
      'senderId': senderId,
      'senderLang': senderLang,
      'originalText': trimmed,
      'timestamp': ServerValue.timestamp,
    });
  }

  /// Translates incoming text into the local reader's selected language.
  Future<String> translateText({
    required String text,
    required String sourceLangCode,
    required String targetLangCode,
  }) async {
    if (sourceLangCode == targetLangCode) return text;

    // Normalize locale codes (e.g. 'en-LR' -> 'en', 'te-IN' -> 'te')
    final sl = sourceLangCode.split('-').first;
    final tl = targetLangCode.split('-').first;

    String baseTranslated = text;
    if (sl != tl) {
      try {
        final uri = Uri.https(
          'translate.googleapis.com',
          '/translate_a/single',
          {
            'client': 'gtx',
            'sl': sl,
            'tl': tl,
            'dt': 't',
            'q': text,
          },
        );
        final response = await http.get(uri).timeout(const Duration(seconds: 4));
        if (response.statusCode == 200) {
          final decoded = jsonDecode(response.body) as List<dynamic>;
          final sentences = decoded[0] as List<dynamic>;
          baseTranslated = sentences.map((s) => s[0].toString()).join();
        }
      } catch (_) {
        baseTranslated = text;
      }
    }

    if (targetLangCode == 'en-LR') {
      return _applyKolokwaStyle(baseTranslated);
    }
    return baseTranslated;
  }

  String _applyKolokwaStyle(String english) {
    return english
        .replaceAll(RegExp(r'\bHow are you\b', caseSensitive: false), 'How you doing, my man')
        .replaceAll(RegExp(r'\bWhat is going on\b', caseSensitive: false), 'Wetin happening')
        .replaceAll(RegExp(r'\bover here\b', caseSensitive: false), 'da side')
        .replaceAll(RegExp(r'\bright now\b', caseSensitive: false), 'dis time');
  }

  /// Cleans up a participant or closes the room on hangup.
  Future<void> leaveRoom({
    required String roomCode,
    required String userId,
    required bool isHost,
  }) async {
    if (isHost) {
      await _roomsRef.child(roomCode).remove();
    } else {
      await _roomsRef.child('$roomCode/participants/$userId').remove();
    }
  }
  Future<void> updateLiveCaption({
    required String roomCode,
    required String senderId,
    required String senderLang,
    required String text,
  }) async {
    await _roomsRef.child('$roomCode/live_captions/$senderId').set({
      'senderId': senderId,
      'senderLang': senderLang,
      'text': text,
      'timestamp': ServerValue.timestamp,
    });
  }

  /// Clears the speaker's live preview bubble once the sentence is finalized.
  Future<void> clearLiveCaption({
    required String roomCode,
    required String senderId,
  }) async {
    await _roomsRef.child('$roomCode/live_captions/$senderId').remove();
  }

  /// Watches live in-progress captions from everyone in the room.
  Stream<DatabaseEvent> watchLiveCaptions(String roomCode) {
    return _roomsRef.child('$roomCode/live_captions').onValue;
  }
}
