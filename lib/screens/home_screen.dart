import 'dart:math';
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
    _roomController.dispose();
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