import 'dart:async';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../models/caption_message.dart';
import '../services/room_service.dart';
import '../services/webrtc_service.dart';
import '../widgets/glass_card.dart';

class ActiveCallScreen extends StatefulWidget {
  final String roomCode;
  final String userId;
  final String myLangCode;
  final String myLangName;
  final bool isHost;

  const ActiveCallScreen({
    super.key,
    required this.roomCode,
    required this.userId,
    required this.myLangCode,
    required this.myLangName,
    required this.isHost,
  });

  @override
  State<ActiveCallScreen> createState() => _ActiveCallScreenState();
}

class _ActiveCallScreenState extends State<ActiveCallScreen> {
  final ScrollController _scrollController = ScrollController();
  final RoomService _roomService = RoomService();
  final WebRtcService _webrtc = WebRtcService();
  final SpeechToText _speech = SpeechToText();

  StreamSubscription<DatabaseEvent>? _captionSub;
  StreamSubscription<DatabaseEvent>? _liveCaptionSub;
  StreamSubscription<DatabaseEvent>? _roomSub;

  bool _incomingAudioMuted = false;
  bool _isEndingCall = false;
  bool _micMuted = false;
  bool _videoEnabled = false;
  bool _speechAvailable = false;
  bool _isListening = false;
  bool _partnerConnected = false;
  bool _hasRemoteVideo = false;

  String _livePartialWords = '';
  String _partnerLiveOriginal = '';
  String _partnerLiveTranslated = '';
  String _partnerLiveLang = '';

  Timer? _silenceTimer;
  Timer? _streamThrottleTimer;
  String _lastSentLive = '';

  final List<CaptionMessage> _messages = [];

  @override
  void initState() {
    super.initState();
    _listenToRoomAndCaptions();
    _initMediaAndSpeech();
  }

  Future<void> _initMediaAndSpeech() async {
    await [Permission.microphone, Permission.camera].request();

    _webrtc.onRemoteStreamUpdated = () {
      if (!mounted) return;
      _webrtc.setIncomingAudioMuted(_incomingAudioMuted);
      setState(() {
        _hasRemoteVideo =
            (_webrtc.remoteRenderer.srcObject?.getVideoTracks().isNotEmpty ?? false);
      });
    };

    try {
      await _webrtc.initialize(
        roomCode: widget.roomCode,
        isHost: widget.isHost,
        enableVideo: _videoEnabled,
      );
    } catch (_) {
      // Continues gracefully in captions-only mode if camera/audio hardware is unavailable
    }

    await _initSpeech();
  }

  void _listenToRoomAndCaptions() {
   _roomSub = _roomService.watchRoom(widget.roomCode).listen((event) async {
      if (!mounted) return;
      final data = event.snapshot.value;
      if (data is Map) {
        if (data['status'] == 'ended') {
          if (_isEndingCall) return;
          _isEndingCall = true;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Call ended'),
              duration: Duration(seconds: 2),
            ),
          );
          await Future.delayed(const Duration(milliseconds: 1200));
          if (mounted) Navigator.of(context).pop();
          return;
        }

        final participants = data['participants'];
        if (participants is Map) {
          setState(() => _partnerConnected = participants.length >= 2);
        }
      }
    });

    // Finalized bubbles
    _captionSub = _roomService.watchCaptions(widget.roomCode).listen((event) async {
      final raw = event.snapshot.value;
      if (raw is! Map) return;

      final incoming = CaptionMessage.fromJson(
        event.snapshot.key ?? DateTime.now().millisecondsSinceEpoch.toString(),
        raw,
      );
      if (incoming.originalText.isEmpty) return;

      final isMe = incoming.senderId == widget.userId;
      final translated = isMe
          ? incoming.originalText
          : await _roomService.translateText(
              text: incoming.originalText,
              sourceLangCode: incoming.senderLang,
              targetLangCode: widget.myLangCode,
            );

      final enriched = CaptionMessage(
        id: incoming.id,
        senderId: incoming.senderId,
        senderLang: incoming.senderLang,
        originalText: incoming.originalText,
        translations: {
          ...incoming.translations,
          widget.myLangCode: translated,
        },
        isFinal: true,
        timestamp: incoming.timestamp,
      );

      if (!mounted) return;
      _addCaption(enriched);
    });

    // Live in-progress streaming bubbles from partner
    _liveCaptionSub =
        _roomService.watchLiveCaptions(widget.roomCode).listen((event) async {
      final raw = event.snapshot.value;
      if (raw is! Map) {
        if (mounted && _partnerLiveOriginal.isNotEmpty) {
          setState(() {
            _partnerLiveOriginal = '';
            _partnerLiveTranslated = '';
            _partnerLiveLang = '';
          });
        }
        return;
      }

      Map? partnerEntry;
      for (final entry in raw.entries) {
        if (entry.key.toString() != widget.userId && entry.value is Map) {
          partnerEntry = entry.value as Map;
          break;
        }
      }

      if (partnerEntry == null) {
        if (mounted && _partnerLiveOriginal.isNotEmpty) {
          setState(() {
            _partnerLiveOriginal = '';
            _partnerLiveTranslated = '';
            _partnerLiveLang = '';
          });
        }
        return;
      }

      final text = partnerEntry['text']?.toString().trim() ?? '';
      final lang = partnerEntry['senderLang']?.toString() ?? 'en-US';
      if (text.isEmpty || text == _partnerLiveOriginal) return;

      if (mounted) {
        setState(() {
          _partnerLiveOriginal = text;
          _partnerLiveLang = lang;
        });
        _scrollToBottom();
      }

      final translated = await _roomService.translateText(
        text: text,
        sourceLangCode: lang,
        targetLangCode: widget.myLangCode,
      );

      if (mounted && _partnerLiveOriginal == text) {
        setState(() => _partnerLiveTranslated = translated);
        _scrollToBottom();
      }
    });
  }

  Future<void> _initSpeech() async {
    _speechAvailable = await _speech.initialize(
      onStatus: (state) {
        if (!mounted) return;
        setState(() => _isListening = state == 'listening');
        if (state == 'done' || state == 'notListening') {
          if (_livePartialWords.trim().isNotEmpty) {
            _commitSpokenWords(_livePartialWords);
          }
          if (!_micMuted && mounted) {
            Future.delayed(const Duration(milliseconds: 200), _startListening);
          }
        }
      },
      onError: (_) {
        if (!_micMuted && mounted) {
          Future.delayed(const Duration(milliseconds: 800), _startListening);
        }
      },
    );

    if (_speechAvailable && !_micMuted) {
      _startListening();
    }
  }

  Future<void> _startListening() async {
    if (!_speechAvailable || _micMuted || _speech.isListening) return;

    final localeId = widget.myLangCode == 'en-LR' ? 'en-US' : widget.myLangCode;
    await _speech.listen(
      listenOptions: SpeechListenOptions(
        localeId: localeId,
        partialResults: true,
        cancelOnError: false,
        listenMode: ListenMode.dictation,
      ),
      onResult: (result) {
        if (!mounted) return;
        final words = result.recognizedWords.trim();
        setState(() => _livePartialWords = words);
        _scrollToBottom();

        _silenceTimer?.cancel();
        if (words.isEmpty) return;

        // Throttled live-streaming push (~300 ms) so partner sees words appear as you talk
        if (_streamThrottleTimer == null || !_streamThrottleTimer!.isActive) {
          _streamThrottleTimer = Timer(const Duration(milliseconds: 300), () {
            if (mounted &&
                _livePartialWords.isNotEmpty &&
                _livePartialWords != _lastSentLive) {
              _lastSentLive = _livePartialWords;
              _roomService.updateLiveCaption(
                roomCode: widget.roomCode,
                senderId: widget.userId,
                senderLang: widget.myLangCode,
                text: _livePartialWords,
              );
            }
          });
        }

        if (result.finalResult) {
          _commitSpokenWords(words);
        } else {
          // Snappier 900 ms pause threshold
          _silenceTimer = Timer(const Duration(milliseconds: 900), () {
            if (mounted && _livePartialWords.isNotEmpty) {
              _commitSpokenWords(_livePartialWords);
            }
          });
        }
      },
    );
  }

  Future<void> _commitSpokenWords(String text) async {
    _silenceTimer?.cancel();
    _streamThrottleTimer?.cancel();
    final finalized = text.trim();
    if (finalized.isEmpty) return;

    setState(() => _livePartialWords = '');
    _lastSentLive = '';
    await _speech.stop();

    await Future.wait([
      _roomService.clearLiveCaption(
        roomCode: widget.roomCode,
        senderId: widget.userId,
      ),
      _roomService.sendCaption(
        roomCode: widget.roomCode,
        senderId: widget.userId,
        senderLang: widget.myLangCode,
        originalText: finalized,
      ),
    ]);

    if (!_micMuted && mounted) {
      Future.delayed(const Duration(milliseconds: 180), _startListening);
    }
  }

  Future<void> _toggleMic() async {
    _silenceTimer?.cancel();
    _streamThrottleTimer?.cancel();
    setState(() => _micMuted = !_micMuted);
    _webrtc.setLocalMicMuted(_micMuted);
    if (_micMuted) {
      await _speech.stop();
      await _roomService.clearLiveCaption(
        roomCode: widget.roomCode,
        senderId: widget.userId,
      );
      setState(() {
        _isListening = false;
        _livePartialWords = '';
        _lastSentLive = '';
      });
    } else {
      await _startListening();
    }
  }

  Future<void> _toggleVideo() async {
    final next = !_videoEnabled;
    setState(() => _videoEnabled = next);
    await _webrtc.setVideoEnabled(next);
  }

  void _toggleIncomingVoice() {
    final next = !_incomingAudioMuted;
    setState(() => _incomingAudioMuted = next);
    _webrtc.setIncomingAudioMuted(next);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _addCaption(CaptionMessage msg) {
    setState(() => _messages.add(msg));
    _scrollToBottom();
  }

  Future<void> _endCall() async {
    _isEndingCall = true;
    _silenceTimer?.cancel();
    _streamThrottleTimer?.cancel();
    await _speech.stop();
    await _captionSub?.cancel();
    await _liveCaptionSub?.cancel();
    await _roomSub?.cancel();
    await _webrtc.dispose();
    await _roomService.leaveRoom(
      roomCode: widget.roomCode,
      userId: widget.userId,
      isHost: widget.isHost,
    );
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _silenceTimer?.cancel();
    _streamThrottleTimer?.cancel();
    _speech.stop();
    _captionSub?.cancel();
    _liveCaptionSub?.cancel();
    _roomSub?.cancel();
    _webrtc.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const royalGold = Color(0xFFD4AF37);
    const brightGold = Color(0xFFF5D061);
    const cardDark = Color(0xFF141418);

    final hasPartnerLive = _partnerLiveOriginal.isNotEmpty;
    final hasMyLive = _livePartialWords.isNotEmpty;
    final totalItems =
        _messages.length + (hasPartnerLive ? 1 : 0) + (hasMyLive ? 1 : 0);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
     title: Row(
          children: [
            GestureDetector(
              onTap: () {
                Clipboard.setData(ClipboardData(text: widget.roomCode));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Room ${widget.roomCode} copied!'),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: royalGold.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: royalGold.withValues(alpha: 0.45)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.lock_outline, size: 14, color: brightGold),
                    const SizedBox(width: 6),
                    Text(
                      'ROOM ${widget.roomCode}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                        color: brightGold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              _partnerConnected ? '• Connected' : '• Waiting for partner',
              style: TextStyle(
                fontSize: 12,
                color: _partnerConnected ? Colors.greenAccent : const Color(0xFF9CA3AF),
              ),
            ),
            const Spacer(),
            Text(
              widget.myLangName.split(' ').first,
              style: const TextStyle(fontSize: 13, color: Color(0xFF9CA3AF)),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: GlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              borderColor: _incomingAudioMuted
                  ? brightGold.withValues(alpha: 0.7)
                  : Colors.white.withValues(alpha: 0.12),
              child: Row(
                children: [
                  _LiveWaveform(isActive: !_incomingAudioMuted || _isListening),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _incomingAudioMuted
                              ? 'Incoming Voice Muted (Captions Only)'
                              : 'Live Voice & Captions Active',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _incomingAudioMuted ? brightGold : Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _micMuted
                              ? 'Microphone muted'
                              : (_isListening ? 'Listening to your voice...' : 'Preparing mic...'),
                          style: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
                        ),
                      ],
                    ),
                  ),
                  if (_videoEnabled || _hasRemoteVideo)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 72,
                        height: 52,
                        decoration: BoxDecoration(
                          color: Colors.black,
                          border: Border.all(color: royalGold.withValues(alpha: 0.6)),
                        ),
                        child: RTCVideoView(
                          _hasRemoteVideo ? _webrtc.remoteRenderer : _webrtc.localRenderer,
                          mirror: !_hasRemoteVideo,
                          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: totalItems == 0
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        'Speak into your microphone or share room ${widget.roomCode} to see live translated captions appear here.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF9CA3AF), height: 1.5),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    itemCount: totalItems,
                    itemBuilder: (context, index) {
                      // 1. Finalized bubbles
                      if (index < _messages.length) {
                        final msg = _messages[index];
                        final isLocalUser = msg.senderId == widget.userId;
                        final speakerName = isLocalUser ? 'You' : 'Partner';
                        final displayText = msg.textForLanguage(widget.myLangCode);

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Align(
                            alignment: isLocalUser
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              constraints: BoxConstraints(
                                maxWidth: MediaQuery.of(context).size.width * 0.84,
                              ),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: isLocalUser
                                    ? royalGold.withValues(alpha: 0.16)
                                    : cardDark,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isLocalUser
                                      ? royalGold.withValues(alpha: 0.45)
                                      : Colors.white.withValues(alpha: 0.1),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$speakerName • ${msg.senderLang}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: isLocalUser
                                          ? brightGold
                                          : const Color(0xFF9CA3AF),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    displayText,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      height: 1.35,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (displayText != msg.originalText) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      msg.originalText,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontStyle: FontStyle.italic,
                                        color: Color(0xFF9CA3AF),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      }

                      // 2. Partner live streaming bubble
                      if (hasPartnerLive && index == _messages.length) {
                        final liveText = _partnerLiveTranslated.isNotEmpty
                            ? _partnerLiveTranslated
                            : _partnerLiveOriginal;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              constraints: BoxConstraints(
                                maxWidth: MediaQuery.of(context).size.width * 0.84,
                              ),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: cardDark.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: brightGold.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Partner • $_partnerLiveLang • live',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: brightGold,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '$liveText ...',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontStyle: FontStyle.italic,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }

                      // 3. My live streaming bubble
                      return Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.84,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: royalGold.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: royalGold.withValues(alpha: 0.3)),
                          ),
                          child: Text(
                            '$_livePartialWords ...',
                            style: const TextStyle(
                              fontSize: 15,
                              fontStyle: FontStyle.italic,
                              color: brightGold,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            decoration: BoxDecoration(
              color: const Color(0xFF0E0E12),
              border: Border(
                top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
              ),
            ),
            child: Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: _toggleIncomingVoice,
                    icon: Icon(
                      _incomingAudioMuted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      color: _incomingAudioMuted ? Colors.black : brightGold,
                    ),
                    label: Text(
                      _incomingAudioMuted
                          ? 'Incoming Voice Muted (Tap to Unmute)'
                          : 'Mute Voice / Read Captions Only',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: _incomingAudioMuted ? Colors.black : brightGold,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _incomingAudioMuted
                          ? brightGold
                          : royalGold.withValues(alpha: 0.16),
                      side: const BorderSide(color: royalGold),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _CircleAction(
                      icon: _micMuted ? Icons.mic_off : Icons.mic,
                      label: _micMuted ? 'Muted' : 'Mic',
                      active: !_micMuted,
                      onTap: _toggleMic,
                    ),
                    _CircleAction(
                      icon: _videoEnabled ? Icons.videocam : Icons.videocam_off,
                      label: 'Video',
                      active: _videoEnabled,
                      onTap: _toggleVideo,
                    ),
                    _CircleAction(
                      icon: Icons.call_end_rounded,
                      label: 'End',
                      isDanger: true,
                      onTap: _endCall,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveWaveform extends StatefulWidget {
  final bool isActive;
  const _LiveWaveform({required this.isActive});

  @override
  State<_LiveWaveform> createState() => _LiveWaveformState();
}

class _LiveWaveformState extends State<_LiveWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(4, (i) {
            final wave = widget.isActive
                ? 8.0 + 14.0 * sin((_controller.value * 2 * pi) + i * 1.1).abs()
                : 6.0;
            return Container(
              width: 3.5,
              height: wave,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFF5D061),
                borderRadius: BorderRadius.circular(4),
              ),
            );
          }),
        );
      },
    );
  }
}

class _CircleAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final bool isDanger;
  final VoidCallback onTap;

  const _CircleAction({
    required this.icon,
    required this.label,
    this.active = true,
    this.isDanger = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = isDanger
        ? const Color(0xFFDC2626)
        : active
            ? const Color(0xFF1F1F26)
            : Colors.white.withValues(alpha: 0.06);

    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: bgColor,
              shape: BoxShape.circle,
              border: Border.all(
                color: isDanger
                    ? Colors.redAccent
                    : Colors.white.withValues(alpha: 0.14),
              ),
            ),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
          ),
        ],
      ),
    );
  }
}