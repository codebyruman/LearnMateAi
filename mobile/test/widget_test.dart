import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/main.dart';

void main() {
  testWidgets('LearnMateApp renders main navigation tabs', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const LearnMateApp());
    await tester.pump();

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
  });
}
