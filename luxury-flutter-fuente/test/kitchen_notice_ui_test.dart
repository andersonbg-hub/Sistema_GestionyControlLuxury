import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luxury_app/data/restaurant_store.dart';
import 'package:luxury_app/main.dart';
import 'package:luxury_app/models/models.dart';
import 'package:luxury_app/views/admin/dashboard_screen.dart';
import 'package:luxury_app/views/kitchen/kitchen_screen.dart';
import 'package:luxury_app/views/login_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void useDesktopView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  RestaurantOrder order(
    int id,
    DateTime since, {
    OrderStatus status = OrderStatus.pending,
    DateTime? notice,
    String dish = 'Chaufa',
  }) => RestaurantOrder(
    id: id,
    tableId: 1,
    tableNumber: 1,
    createdAt: since,
    kitchenNoticeAt: notice,
    lines: [
      OrderLine(
        id: id * 10,
        menuItemId: 1,
        name: dish,
        quantity: 2,
        unitPrice: 10,
        status: status,
        waiterService: false,
        createdAt: since,
      ),
    ],
  );

  testWidgets('Resumen avisa a Cocina y muestra su respuesta', (tester) async {
    useDesktopView(tester);
    // 12:00 en Lima.
    final noon = DateTime.utc(2026, 11, 28, 17);
    var now = noon;
    final store = RestaurantStore(now: () => now)
      ..role = StaffRole.administrator;
    addTearDown(store.dispose);
    store.orders
      ..clear()
      ..addAll([
        order(7, noon.subtract(const Duration(minutes: 30))),
        order(8, noon.subtract(const Duration(minutes: 5))),
      ]);
    final alerts = store.alerts.length;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: store,
            builder: (context, _) => AdminScreen(store: store),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 pedido en espera'), findsOneWidget);

    Finder button(String label) => find.widgetWithText(TextButton, label);
    // Centrado, para que la cabecera fija no tape el botón.
    await Scrollable.ensureVisible(
      tester.element(button('Avisar a cocina')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tester.tap(button('Avisar a cocina'));
    await tester.pumpAndSettle();

    expect(store.unseenKitchenNotices.map((order) => order.id), [7]);
    expect(store.alerts.length, alerts, reason: 'No pasa por Inventario');
    expect(
      find.text('Avisado hace 0 min · Cocina aún no confirma'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextButton>(button('Aviso enviado')).onPressed,
      isNull,
    );

    store.role = StaffRole.kitchen;
    await store.acknowledgeKitchenNotice(store.orders.first);
    store.role = StaffRole.administrator;
    await tester.pumpAndSettle();
    expect(find.text('Cocina enterada hace 0 min'), findsOneWidget);

    // El paso del tiempo actualiza la fila sin que cambien los datos.
    now = noon.add(const Duration(minutes: 5));
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Cocina enterada hace 5 min'), findsOneWidget);
    expect(
      tester.widget<TextButton>(button('Volver a avisar')).onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('La campana de Cocina confirma el aviso y abre Comandas', (
    tester,
  ) async {
    useDesktopView(tester);
    await tester.pumpWidget(const LuxuryApp());
    await tester.pumpAndSettle();
    final store = tester.widget<LoginScreen>(find.byType(LoginScreen)).store;
    Finder bell(int count) => find.byTooltip('Pedidos en espera ($count)');

    for (final role in [StaffRole.kitchen, StaffRole.headChef]) {
      await store.loginDemo(role);
      final since = DateTime.now();
      store.orders
        ..clear()
        ..addAll([order(81, since, notice: since), order(82, since)]);
      await store.refresh();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Historial').hitTestable().first);
      await tester.pumpAndSettle();
      expect(find.text('Comandas de cocina'), findsNothing);

      await tester.tap(bell(1));
      await tester.pumpAndSettle();
      Finder inDialog(Finder finder) =>
          find.descendant(of: find.byType(AlertDialog), matching: finder);
      expect(inDialog(find.text('Mesa 1 · #81')), findsOneWidget);
      expect(inDialog(find.text('Mesa 1 · #82')), findsNothing);
      expect(inDialog(find.textContaining('2× Chaufa')), findsOneWidget);

      await tester.tap(inDialog(find.text('Enterado')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Comandas de cocina'), findsOneWidget);
      expect(bell(0), findsOneWidget);
      expect(store.orders.first.kitchenNoticeSeenAt, isNotNull);
    }

    await store.loginDemo(StaffRole.waiter);
    await tester.pumpAndSettle();
    expect(find.byTooltip(RegExp('^Pedidos en espera')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Comandas pone primero los pedidos avisados y los marca', (
    tester,
  ) async {
    useDesktopView(tester);
    final store = RestaurantStore()..role = StaffRole.kitchen;
    addTearDown(store.dispose);
    final now = DateTime.now();
    final older = now.subtract(const Duration(seconds: 3));
    store.orders
      ..clear()
      ..addAll([
        order(91, older),
        order(92, now, notice: now),
        order(93, older, status: OrderStatus.preparing),
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: store,
          builder: (context, _) => KitchenScreen(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    double top(int id) => tester.getTopLeft(find.text('Mesa 1 · #$id')).dy;
    final badge = find.text('AVISO DE ADMINISTRACIÓN · hace 0 min');
    expect(top(92), lessThan(top(91)));
    expect(badge, findsOneWidget);

    RestaurantOrder noticed() =>
        store.orders.firstWhere((order) => order.id == 92);
    await store.advanceOrder(noticed(), forStage: OrderStatus.pending);
    await tester.pumpAndSettle();
    expect(top(92), lessThan(top(93)));
    expect(badge, findsOneWidget);

    await store.advanceOrder(noticed(), forStage: OrderStatus.preparing);
    await tester.pumpAndSettle();
    expect(badge, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
