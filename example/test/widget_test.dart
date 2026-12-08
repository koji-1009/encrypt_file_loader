import 'package:example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('MyApp builds, and disposes its loader', (tester) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('no loaded data'), findsOneWidget);
    expect(find.text('load plain text'), findsOneWidget);
    expect(find.text('load aes cbc'), findsOneWidget);

    // Unmounting the page closes its loader, which was never used, so no
    // database is opened.
    await tester.pumpWidget(const SizedBox());
  });
}
