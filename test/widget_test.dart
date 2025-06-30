import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_street_map/open_street_map.dart';

void main() {
  testWidgets('خريطة تظهر مع زر الموقع الحالي', (WidgetTester tester) async {
    // بناء واجهة الخريطة
    await tester.pumpWidget(const MaterialApp(home: OpenStreetMap()));

    // التأكد من وجود مؤشر التحميل في البداية (لأن الموقع لم يتحمل بعد)
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // محاكاة انتهاء تحميل الموقع (تخطي المؤقتات وأحداث setState)
    await tester.pumpAndSettle();

    // التأكد من وجود زر الموقع الحالي
    expect(find.byIcon(Icons.my_location), findsOneWidget);
  });
}
