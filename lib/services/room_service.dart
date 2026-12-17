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
    await _roomsRef.child('$roomCode/participants/$hostId').onDisconnect().remove();
await _roomsRef.child('$roomCode/live_captions/$hostId').onDisconnect().remove();
await _roomsRef.child('$roomCode/status').onDisconnect().set('ended');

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
    await roomRef.child('participants/$guestId').onDisconnect().remove();
await roomRef.child('live_captions/$guestId').onDisconnect().remove();
await roomRef.child('status').onDisconnect().set('ended');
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
    await _roomsRef.child('$roomCode/status').set('ended');
    await _roomsRef.child('$roomCode/live_captions/$userId').remove();
    await _roomsRef.child('$roomCode/participants/$userId').remove();

    // Clean up the room completely if the host ends it
    if (isHost) {
      await Future.delayed(const Duration(seconds: 2));
      await _roomsRef.child(roomCode).remove();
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
  // --- Step 1: Direct Calling (@handle + incoming_calls) ---

  final DatabaseReference _usersRef = FirebaseDatabase.instance.ref('users');
  final DatabaseReference _callsRef =
      FirebaseDatabase.instance.ref('incoming_calls');

  /// Normalizes a handle so "@Prince", "Prince ", and "prince" all resolve to "prince".
  String normalizeHandle(String raw) {
    return raw.trim().toLowerCase().replaceAll('@', '');
  }

  /// Registers or updates a user's handle in Firebase and sets up presence cleanup.
  Future<void> registerUser({
    required String handle,
    required String userId,
    required String langCode,
  }) async {
    final clean = normalizeHandle(handle);
    if (clean.isEmpty) return;

    final userRef = _usersRef.child(clean);
    await userRef.set({
      'handle': clean,
      'userId': userId,
      'lang': langCode,
      'online': true,
      'lastSeen': ServerValue.timestamp,
    });

    // Marks the user offline automatically if they close the tab or lose internet
    await userRef.child('online').onDisconnect().set(false);
    await userRef.child('lastSeen').onDisconnect().set(ServerValue.timestamp);
  }

  /// Checks if a target handle exists in Firebase.
  Future<bool> doesUserExist(String handle) async {
    final clean = normalizeHandle(handle);
    if (clean.isEmpty) return false;
    final snap = await _usersRef.child(clean).get();
    return snap.exists;
  }

  /// Creates a room and rings the target handle. Returns the generated roomCode.
  Future<String> callUser({
    required String callerHandle,
    required String callerId,
    required String callerLang,
    required String targetHandle,
  }) async {
    final cleanTarget = normalizeHandle(targetHandle);
    final cleanCaller = normalizeHandle(callerHandle);

    final roomCode = await createRoom(
      hostId: callerId,
      hostLang: callerLang,
    );

    final inviteRef = _callsRef.child(cleanTarget);
    await inviteRef.set({
      'fromHandle': cleanCaller,
      'fromId': callerId,
      'callerLang': callerLang,
      'roomCode': roomCode,
      'status': 'ringing',
      'createdAt': ServerValue.timestamp,
    });

    // Automatically clear the ring if the caller closes their tab while ringing
    await inviteRef.onDisconnect().remove();
    return roomCode;
  }

  /// Listens for incoming calls directed at this user's handle.
  Stream<DatabaseEvent> watchIncomingCall(String myHandle) {
    final clean = normalizeHandle(myHandle);
    return _callsRef.child(clean).onValue;
  }

  /// Updates an incoming call status ('accepted' or 'declined') or removes it.
  Future<void> respondToIncomingCall({
    required String myHandle,
    required String status,
  }) async {
    final clean = normalizeHandle(myHandle);
    await _callsRef.child('$clean/status').set(status);
  }

  /// Clears the incoming call node once handled or cancelled.
  Future<void> clearIncomingCall(String targetHandle) async {
    final clean = normalizeHandle(targetHandle);
    await _callsRef.child(clean).remove();
  }
}
