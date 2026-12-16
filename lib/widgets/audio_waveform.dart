import 'dart:math';
import 'package:flutter/material.dart';

class LiveWaveformIndicator extends StatefulWidget {
  final bool isMuted;
  final Color activeColor;

  const LiveWaveformIndicator({
    super.key,
    required this.isMuted,
    this.activeColor = const Color(0xFFF5D061),
  });

  @override
  State<LiveWaveformIndicator> createState() => _LiveWaveformIndicatorState();
}

class _LiveWaveformIndicatorState extends State<LiveWaveformIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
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
            final phase = (_controller.value + (i * 0.25)) % 1.0;
            final height = widget.isMuted ? 6.0 : 8.0 + (sin(phase * pi) * 18.0);
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              width: 4,
              height: height,
              decoration: BoxDecoration(
                color: widget.isMuted ? const Color(0xFF9CA3AF) : widget.activeColor,
                borderRadius: BorderRadius.circular(4),
              ),
            );
          }),
        );
      },
    );
  }
}