import 'package:flutter_test/flutter_test.dart';
import 'package:asistente_personal/main.dart';

void main() {
  testWidgets('Carga inicial de la app', (WidgetTester tester) async {
    await tester.pumpWidget(const AsistentePersonalApp());
  });
}