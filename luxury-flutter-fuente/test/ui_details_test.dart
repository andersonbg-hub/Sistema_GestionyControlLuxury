import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luxury_app/data/restaurant_store.dart';
import 'package:luxury_app/models/models.dart';
import 'package:luxury_app/views/kitchen/kitchen_screen.dart';
import 'package:luxury_app/views/waiter/waiter_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  void useDesktopView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('Nuevo pedido se abre al tocar la fila de la mesa', (
    tester,
  ) async {
    useDesktopView(tester);
    final store = RestaurantStore()..role = StaffRole.waiter;
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: WaiterScreen(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Nuevo pedido'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.expand_more), findsNothing);

    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Mesa 1')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(find.byKey(const ValueKey('order-menu-panel')), findsOneWidget);
    expect(find.textContaining('· Mesa 1'), findsWidgets);
  });

  for (final (quantity, message) in [
    (3, 'Se descontará 1 unidad de "Arroz". Quedarán 2.'),
    (2, 'Se descontará 1 unidad de "Arroz". Quedará 1.'),
    (
      1,
      '"Arroz" tiene una sola unidad. Se eliminará completamente de la comanda.',
    ),
  ]) {
    testWidgets('Cocina confirma el descarte con $quantity unidades', (
      tester,
    ) async {
      useDesktopView(tester);
      final store = RestaurantStore()..role = StaffRole.kitchen;
      addTearDown(store.dispose);
      store.orders
        ..clear()
        ..add(
          RestaurantOrder(
            id: 41,
            tableId: 1,
            tableNumber: 1,
            createdAt: DateTime.now(),
            lines: [
              OrderLine(
                menuItemId: 1,
                name: 'Arroz',
                quantity: quantity,
                unitPrice: 8,
              ),
            ],
          ),
        );
      await tester.pumpWidget(MaterialApp(home: KitchenScreen(store: store)));
      await tester.pumpAndSettle();
      final discard = find.byKey(const ValueKey('discard-kitchen-line-1'));
      await tester.ensureVisible(discard);
      await tester.pumpAndSettle();
      await tester.tap(discard);
      await tester.pumpAndSettle();

      expect(find.text(message), findsOneWidget);
    });
  }
}
