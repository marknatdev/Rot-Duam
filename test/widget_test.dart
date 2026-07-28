import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/app.dart';

void main() {
  testWidgets('home presents the Apple-inspired rail planner', (tester) async {
    await tester.pumpWidget(const RotDuamApp());
    await tester.pumpAndSettle();

    expect(find.text('รถด่วน'), findsOneWidget);
    expect(find.text('ไปที่ไหนดี?'), findsOneWidget);
    expect(find.text('ค้นหาเส้นทาง'), findsOneWidget);
  });
}
