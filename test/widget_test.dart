import 'package:flutter_test/flutter_test.dart';
import 'package:caption_call/main.dart';

void main() {
  testWidgets('CaptionCall smoke test', (tester) async {
    await tester.pumpWidget(const CaptionCallApp());
    expect(find.text('CaptionCall'), findsOneWidget);
  });
}