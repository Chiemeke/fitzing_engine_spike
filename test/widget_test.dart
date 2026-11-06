import 'package:fitzing_engine_spike/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('spike home loads', (tester) async {
    await tester.pumpWidget(const SpikeApp());
    expect(find.textContaining('interpreter'), findsOneWidget);
  });
}
