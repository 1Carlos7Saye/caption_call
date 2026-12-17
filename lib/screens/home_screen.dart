import 'dart:math';
import 'dart:async';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import '../services/room_service.dart';
import '../widgets/glass_card.dart';
import 'call_screen.dart';

const kSupportedLanguages = [
  {'code': 'en-US', 'name': 'English', 'flag': '🇺🇸'},
  {'code': 'en-LR', 'name': 'Liberian English (Kolokwa)', 'flag': '🇱🇷'},
  {'code': 'es-ES', 'name': 'Spanish (Español)', 'flag': '🇪🇸'},
  {'code': 'fr-FR', 'name': 'French (Français)', 'flag': '🇫🇷'},
  {'code': 'te-IN', 'name': 'Telugu (తెలుగు)', 'flag': '🇮🇳'},
];

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _roomController = TextEditingController();
  final RoomService _roomService = RoomService();
  late final String _userId;
  String _selectedLangCode = 'en-US';
  bool _isBusy = false;

  final TextEditingController _myHandleController = TextEditingController();
  final TextEditingController _targetHandleController = TextEditingController();
  StreamSubscription<DatabaseEvent>? _incomingCallSub;
  bool _isRegistered = false;
  bool _showingIncomingDialog = false;

  Future<void> _registerMyHandle() async {
    final raw = _myHandleController.text.trim();
    if (raw.isEmpty) {
      _showSnack('Enter a handle first (e.g. prince)');
      return;
    }
    final clean = _roomService.normalizeHandle(raw);

    await _roomService.registerUser(
      handle: clean,
      userId: _userId, // use your existing local userId variable
      langCode: _selectedLangCode, // use your existing language code variable
    );

    _incomingCallSub?.cancel();
    _incomingCallSub = _roomService.watchIncomingCall(clean).listen((event) {
      if (!mounted) return;
      final data = event.snapshot.value;
      if (data is! Map) return;
      if (data['status'] == 'ringing' && !_showingIncomingDialog) {
        _showIncomingCallDialog(
          myHandle: clean,
          fromHandle: data['fromHandle']?.toString() ?? 'Someone',
          callerLang: data['callerLang']?.toString() ?? 'en-US',
          roomCode: data['roomCode']?.toString() ?? '',
        );
      }
    });

    setState(() => _isRegistered = true);
    _showSnack('Online as @$clean');
  }

  Future<void> _callByHandle() async {
    if (!_isRegistered) {
      _showSnack('Set your @handle first so they can see who is calling');
      return;
    }
    final target = _roomService.normalizeHandle(_targetHandleController.text);
    if (target.isEmpty) {
      _showSnack('Enter a friend\'s @handle to call');
      return;
    }
    final me = _roomService.normalizeHandle(_myHandleController.text);
    if (target == me) {
      _showSnack('You cannot call yourself');
      return;
    }

    final exists = await _roomService.doesUserExist(target);
    if (!exists) {
      _showSnack('@$target is not registered yet');
      return;
    }

    final roomCode = await _roomService.callUser(
      callerHandle: me,
      callerId: _userId,
      callerLang: _selectedLangCode,
      targetHandle: target,
    );

    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ActiveCallScreen(
          roomCode: roomCode,
          userId: _userId,
          myLangCode: _selectedLangCode,
          myLangName: _selectedLangName,
          isHost: true,
        ),
      ),
    );
  }

  void _showIncomingCallDialog({
    required String myHandle,
    required String fromHandle,
    required String callerLang,
    required String roomCode,
  }) {
    _showingIncomingDialog = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141418),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFFD4AF37)),
        ),
        title: const Text(
          'Incoming CaptionCall',
          style: TextStyle(color: Color(0xFFF5D061), fontWeight: FontWeight.bold),
        ),
        content: Text(
          '@$fromHandle ($callerLang) is calling you...',
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              _showingIncomingDialog = false;
              await _roomService.respondToIncomingCall(
                myHandle: myHandle,
                status: 'declined',
              );
              await _roomService.clearIncomingCall(myHandle);
            },
            child: const Text('Decline', style: TextStyle(color: Colors.redAccent)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD4AF37),
              foregroundColor: Colors.black,
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              _showingIncomingDialog = false;
              await _roomService.respondToIncomingCall(
                myHandle: myHandle,
                status: 'accepted',
              );
              final joined = await _roomService.joinRoom(
                roomCode: roomCode,
                guestId: _userId,
                guestLang: _selectedLangCode,
              );
              await _roomService.clearIncomingCall(myHandle);

              if (joined && mounted) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ActiveCallScreen(
                      roomCode: roomCode,
                      userId: _userId,
                      myLangCode: _selectedLangCode,
                      myLangName: _selectedLangName,
                      isHost: false,
                    ),
                  ),
                );
              }
            },
            child: const Text('Answer', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void initState() {
    super.initState();
    _userId = 'user_${100000 + Random().nextInt(900000)}';
  }

  String get _selectedLangName => kSupportedLanguages
      .firstWhere((e) => e['code'] == _selectedLangCode)['name']!;

  Future<void> _createRoom() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final code = await _roomService.createRoom(
        hostId: _userId,
        hostLang: _selectedLangCode,
      );
      if (!mounted) return;
      _enterCallScreen(roomCode: code, isHost: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to create room: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _joinRoom() async {
    if (_isBusy) return;
    final code = _roomController.text.trim();
    if (code.length != 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid 4-digit room code.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isBusy = true);
    try {
      final joined = await _roomService.joinRoom(
        roomCode: code,
        guestId: _userId,
        guestLang: _selectedLangCode,
      );
      if (!mounted) return;
      if (!joined) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Room $code was not found.'),
            backgroundColor: Colors.redAccent,
          ),
        );
        return;
      }
      _enterCallScreen(roomCode: code, isHost: false);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to join room: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _enterCallScreen({required String roomCode, required bool isHost}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ActiveCallScreen(
          roomCode: roomCode,
          userId: _userId,
          myLangCode: _selectedLangCode,
          myLangName: _selectedLangName,
          isHost: isHost,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _roomController.dispose(); // your existing line
    _incomingCallSub?.cancel();
    _myHandleController.dispose();
    _targetHandleController.dispose();
    super.dispose();
  }

  

  @override
  Widget build(BuildContext context) {
    const royalGold = Color(0xFFD4AF37);
    const brightGold = Color(0xFFF5D061);
    const mutedText = Color(0xFF9CA3AF);

    return Scaffold(
      body: Stack(
        children: [
          Positioned(
            top: -120,
            right: -80,
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: royalGold.withValues(alpha: 0.14),
              ),
            ),
          ),
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: royalGold.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: royalGold.withValues(alpha: 0.4)),
                        ),
                        child: const Icon(Icons.subtitles_rounded, color: brightGold, size: 28),
                      ),
                      const SizedBox(width: 14),
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CaptionCall',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.5,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            'Live Multilingual Voice & Video',
                            style: TextStyle(fontSize: 13, color: mutedText),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 36),
                  GlassCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'I SPEAK & READ IN',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.4,
                            color: brightGold,
                          ),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          initialValue: _selectedLangCode,
                          dropdownColor: const Color(0xFF1C1C22),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: royalGold),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Colors.black.withValues(alpha: 0.4),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                            ),
                          ),
                          items: kSupportedLanguages.map((lang) {
                            return DropdownMenuItem<String>(
                              value: lang['code'],
                              child: Text(
                                '${lang['flag']}  ${lang['name']}',
                                style: const TextStyle(fontSize: 15, color: Colors.white),
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _selectedLangCode = val);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),

                 GlassCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Direct Call by @handle',
                          style: TextStyle(
                            color: Color(0xFFF5D061),
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _myHandleController,
                                style: const TextStyle(color: Colors.white),
                                decoration: InputDecoration(
                                  hintText: 'Your handle (e.g. prince)',
                                  hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                                  prefixText: '@',
                                  prefixStyle: const TextStyle(
                                    color: Color(0xFFF5D061),
                                    fontWeight: FontWeight.bold,
                                  ),
                                  filled: true,
                                  fillColor: Colors.black.withValues(alpha: 0.45),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(
                                      color: Color(0xFFD4AF37),
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton(
                              onPressed: _registerMyHandle,
                              child: Text(_isRegistered ? 'Online' : 'Go Online'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _targetHandleController,
                                style: const TextStyle(color: Colors.white),
                                decoration: InputDecoration(
                                  hintText: 'Friend handle (e.g. marie)',
                                  hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                                  prefixText: '@',
                                  prefixStyle: const TextStyle(
                                    color: Color(0xFFF5D061),
                                    fontWeight: FontWeight.bold,
                                  ),
                                  filled: true,
                                  fillColor: Colors.black.withValues(alpha: 0.45),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(
                                      color: Color(0xFFD4AF37),
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: _callByHandle,
                              icon: const Icon(Icons.call, size: 18),
                              label: const Text('Call'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
       
  const SizedBox(height: 16),

                  GlassCard(
                    borderColor: royalGold.withValues(alpha: 0.35),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Start a New Call',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Generate a 4-digit room code and share it to translate both voices live.',
                          style: TextStyle(fontSize: 13, color: mutedText, height: 1.4),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: ElevatedButton.icon(
                            onPressed: _isBusy ? null : _createRoom,
                            icon: const Icon(Icons.add_call, color: Colors.black),
                            label: Text(
                              _isBusy ? 'Connecting...' : 'Create Room',
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: royalGold,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  GlassCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Join with 4-Digit Code',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _roomController,
                                keyboardType: TextInputType.number,
                                maxLength: 4,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 8,
                                  color: brightGold,
                                ),
                                decoration: InputDecoration(
                                  counterText: '',
                                  hintText: '4821',
                                  hintStyle: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.2),
                                    letterSpacing: 8,
                                  ),
                                  filled: true,
                                  fillColor: Colors.black.withValues(alpha: 0.45),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              height: 56,
                              child: OutlinedButton(
                                onPressed: _isBusy ? null : _joinRoom,
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: royalGold, width: 1.5),
                                  padding: const EdgeInsets.symmetric(horizontal: 24),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: const Text(
                                  'Join',
                                  style: TextStyle(
                                    color: brightGold,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}