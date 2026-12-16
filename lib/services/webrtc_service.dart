import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

class WebRtcService {
  final DatabaseReference _roomsRef = FirebaseDatabase.instance.ref('rooms');

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  MediaStream? _remoteStream;

  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();

  final List<StreamSubscription> _subscriptions = [];
  bool _remoteDescriptionSet = false;
  final List<RTCIceCandidate> _pendingCandidates = [];

  VoidCallback? onRemoteStreamUpdated;

  static const Map<String, dynamic> _iceConfig = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
  };

  Future<void> initialize({
    required String roomCode,
    required bool isHost,
    required bool enableVideo,
  }) async {
    await localRenderer.initialize();
    await remoteRenderer.initialize();

    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': enableVideo
          ? {'facingMode': 'user', 'width': 640, 'height': 480}
          : false,
    });
    localRenderer.srcObject = _localStream;

    _peerConnection = await createPeerConnection(_iceConfig);

    for (final track in _localStream!.getTracks()) {
      await _peerConnection!.addTrack(track, _localStream!);
    }

    _peerConnection!.onTrack = (RTCTrackEvent event) {
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams.first;
        remoteRenderer.srcObject = _remoteStream;
        onRemoteStreamUpdated?.call();
      }
    };

    final signalingRef = _roomsRef.child('$roomCode/webrtc');
    final myCandidatesPath = isHost ? 'callerCandidates' : 'calleeCandidates';
    final peerCandidatesPath = isHost ? 'calleeCandidates' : 'callerCandidates';

    _peerConnection!.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null) return;
      signalingRef.child(myCandidatesPath).push().set({
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      });
    };

    if (isHost) {
      final offer = await _peerConnection!.createOffer();
      await _peerConnection!.setLocalDescription(offer);
      await signalingRef.child('offer').set({
        'sdp': offer.sdp,
        'type': offer.type,
      });

      _subscriptions.add(
        signalingRef.child('answer').onValue.listen((event) async {
          final data = event.snapshot.value;
          if (data is Map && !_remoteDescriptionSet) {
            final answer = RTCSessionDescription(
              data['sdp']?.toString(),
              data['type']?.toString(),
            );
            await _peerConnection!.setRemoteDescription(answer);
            _remoteDescriptionSet = true;
            await _flushPendingCandidates();
          }
        }),
      );
    } else {
      _subscriptions.add(
        signalingRef.child('offer').onValue.listen((event) async {
          final data = event.snapshot.value;
          if (data is Map && !_remoteDescriptionSet) {
            final offer = RTCSessionDescription(
              data['sdp']?.toString(),
              data['type']?.toString(),
            );
            await _peerConnection!.setRemoteDescription(offer);
            _remoteDescriptionSet = true;
            await _flushPendingCandidates();

            final answer = await _peerConnection!.createAnswer();
            await _peerConnection!.setLocalDescription(answer);
            await signalingRef.child('answer').set({
              'sdp': answer.sdp,
              'type': answer.type,
            });
          }
        }),
      );
    }

    _subscriptions.add(
      signalingRef.child(peerCandidatesPath).onChildAdded.listen((event) async {
        final data = event.snapshot.value;
        if (data is Map) {
          final candidate = RTCIceCandidate(
            data['candidate']?.toString(),
            data['sdpMid']?.toString(),
            (data['sdpMLineIndex'] as num?)?.toInt(),
          );
          if (_remoteDescriptionSet) {
            await _peerConnection!.addCandidate(candidate);
          } else {
            _pendingCandidates.add(candidate);
          }
        }
      }),
    );
  }

  Future<void> _flushPendingCandidates() async {
    for (final c in _pendingCandidates) {
      await _peerConnection?.addCandidate(c);
    }
    _pendingCandidates.clear();
  }

  /// Mutes or unmutes the partner's incoming WebRTC voice track without affecting live captions.
  void setIncomingAudioMuted(bool muted) {
    final audioTracks = _remoteStream?.getAudioTracks() ?? [];
    for (final track in audioTracks) {
      track.enabled = !muted;
    }
  }

  /// Toggles outgoing microphone audio track.
  void setLocalMicMuted(bool muted) {
    final audioTracks = _localStream?.getAudioTracks() ?? [];
    for (final track in audioTracks) {
      track.enabled = !muted;
    }
  }

  /// Enables or disables local camera video track dynamically during a call.
  Future<void> setVideoEnabled(bool enabled) async {
    if (_localStream == null) return;
    final existingVideo = _localStream!.getVideoTracks();

    if (existingVideo.isNotEmpty) {
      for (final track in existingVideo) {
        track.enabled = enabled;
      }
      return;
    }

    if (enabled) {
      final camStream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {'facingMode': 'user', 'width': 640, 'height': 480},
      });
      final videoTrack = camStream.getVideoTracks().first;
      await _localStream!.addTrack(videoTrack);
      await _peerConnection?.addTrack(videoTrack, _localStream!);
      localRenderer.srcObject = _localStream;
    }
  }

  Future<void> dispose() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    _localStream?.getTracks().forEach((t) => t.stop());
    _remoteStream?.getTracks().forEach((t) => t.stop());
    await _localStream?.dispose();
    await _remoteStream?.dispose();
    await _peerConnection?.close();
    await localRenderer.dispose();
    await remoteRenderer.dispose();
  }
}