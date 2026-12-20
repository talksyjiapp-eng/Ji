import 'package:flutter_test/flutter_test.dart';
import 'package:ji_agent/main.dart';

void main() {
  testWidgets('JiApp smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const JiApp());
    expect(find.text('JI // AUTONOMOUS CORE'), findsOneWidget);
  });
}
