import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:luxury_app/data/restaurant_store.dart';
import 'package:luxury_app/models/models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // 12:00 en Lima.
  final noon = DateTime.utc(2026, 11, 28, 17);
  late DateTime now;

  OrderLine line(
    int minutesAgo, {
    OrderStatus status = OrderStatus.pending,
    bool waiter = false,
    String name = 'Chaufa',
  }) => OrderLine(
    menuItemId: 1,
    name: name,
    quantity: 1,
    unitPrice: 10,
    status: status,
    waiterService: waiter,
    createdAt: noon.subtract(Duration(minutes: minutesAgo)),
  );

  RestaurantOrder order(
    int id,
    List<OrderLine> lines, {
    OrderStatus status = OrderStatus.pending,
    bool pendingSync = false,
  }) => RestaurantOrder(
    id: id,
    tableId: id,
    tableNumber: id,
    createdAt: noon.subtract(const Duration(minutes: 40)),
    status: status,
    pendingSync: pendingSync,
    lines: lines,
  );

  RestaurantStore demoStore(List<RestaurantOrder> orders) {
    now = noon;
    final store = RestaurantStore(now: () => now)
      ..role = StaffRole.administrator;
    addTearDown(store.dispose);
    store.orders
      ..clear()
      ..addAll(orders);
    return store;
  }

  List<int> ids(Iterable<RestaurantOrder> orders) =>
      orders.map((order) => order.id).toList();

  test('Esperan los platos de cocina de hoy con 20 minutos o más', () {
    final store = demoStore([
      order(1, [line(20)]),
      order(2, [line(19)]),
      order(3, [line(30, status: OrderStatus.preparing)]),
      order(4, [line(30, status: OrderStatus.ready)]),
      order(5, [line(30, waiter: true)]),
      order(6, [line(30)], status: OrderStatus.cancelled),
      order(7, [line(30)], pendingSync: true),
      order(8, [line(24 * 60)]),
      // Un consumo recién agregado no convierte al pedido en espera.
      order(9, [line(30, status: OrderStatus.ready), line(2)]),
    ]);

    expect(ids(store.delayedKitchenOrders), unorderedEquals([1, 3]));
  });

  test('El aviso cubre solo los platos que ya estaban pedidos', () async {
    final store = demoStore([
      order(1, [line(25)]),
    ]);
    await store.notifyKitchen(store.delayedKitchenOrders);

    expect(ids(store.unseenKitchenNotices), [1]);
    now = noon.add(const Duration(minutes: 1));
    store.orders[0] = store.orders[0].copyWith(
      lines: [
        line(25, status: OrderStatus.ready),
        line(-1, name: 'Agregado'),
      ],
    );
    expect(store.noticedKitchenLines(store.orders[0]), isEmpty);
    expect(store.unseenKitchenNotices, isEmpty);
  });

  test(
    'Cocina confirma y Administración puede repetir a los 5 minutos',
    () async {
      final store = demoStore([
        order(1, [line(25)]),
      ]);
      await store.notifyKitchen(store.delayedKitchenOrders);
      expect(store.canNotifyKitchen(store.orders[0]), isFalse);

      store.role = StaffRole.kitchen;
      now = noon.add(const Duration(minutes: 2));
      await store.acknowledgeKitchenNotice(store.orders[0]);
      expect(store.unseenKitchenNotices, isEmpty);
      expect(store.orders[0].kitchenNoticeSeenAt, now);
      expect(store.noticedKitchenLines(store.orders[0]), hasLength(1));

      store.role = StaffRole.administrator;
      now = noon.add(const Duration(minutes: 4, seconds: 59));
      await expectLater(
        store.notifyKitchen([store.orders[0]]),
        throwsStateError,
      );
      now = noon.add(const Duration(minutes: 5));
      await store.notifyKitchen([store.orders[0]]);
      expect(ids(store.unseenKitchenNotices), [1]);
    },
  );

  test('Cada rol hace solo su parte', () async {
    final store = demoStore([
      order(1, [line(25)]),
    ]);
    for (final role in [
      StaffRole.waiter,
      StaffRole.cashier,
      StaffRole.kitchen,
      StaffRole.headChef,
    ]) {
      store.role = role;
      await expectLater(
        store.notifyKitchen([store.orders[0]]),
        throwsStateError,
      );
    }
    store.role = StaffRole.manager;
    await store.notifyKitchen([store.orders[0]]);
    await expectLater(
      store.acknowledgeKitchenNotice(store.orders[0]),
      throwsStateError,
    );
    store.role = StaffRole.headChef;
    await store.acknowledgeKitchenNotice(store.orders[0]);
    expect(store.unseenKitchenNotices, isEmpty);
  });

  test('El aviso se conserva al guardar el pedido', () {
    final saved = order(1, [line(25)]).copyWith(
      kitchenNoticeAt: noon,
      kitchenNoticeSeenAt: noon.add(const Duration(minutes: 1)),
    );
    final restored = RestaurantOrder.fromJson(saved.toJson());
    expect(restored.kitchenNoticeAt, saved.kitchenNoticeAt);
    expect(restored.kitchenNoticeSeenAt, saved.kitchenNoticeSeenAt);
  });

  /// Store conectado a un Supabase simulado.
  RestaurantStore connected(
    Future<http.Response?> Function(http.Request request) handle,
  ) {
    now = noon;
    final client = SupabaseClient(
      'https://test.supabase.co',
      'sb_publishable_test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient(
        (request) async =>
            await handle(request) ??
            http.Response(
              '[]',
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            ),
      ),
    );
    final store = RestaurantStore(client: client, now: () => now);
    addTearDown(() async {
      store.dispose();
      await client.dispose();
    });
    store.orders.addAll([
      order(1, [line(25)]),
      order(2, [line(5)]),
    ]);
    return store;
  }

  test('Conectado, avisa y confirma con las funciones de Supabase', () async {
    final calls = <String, Object?>{};
    final store = connected((request) async {
      if (request.url.path.startsWith('/rest/v1/rpc/')) {
        calls[request.url.pathSegments.last] = jsonDecode(request.body);
      }
      if (request.url.path == '/rest/v1/pedidos') {
        return http.Response(
          jsonEncode([
            {
              'id': 1,
              'estado': 'PENDIENTE',
              'creado_en': noon.toIso8601String(),
              'aviso_cocina_en': noon.toIso8601String(),
              'aviso_cocina_visto_en': null,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }
      return null;
    })..role = StaffRole.administrator;

    await store.notifyKitchen(store.orders.toList());
    expect(calls['avisar_cocina_pedidos'], {
      'p_pedido_ids': [1],
    });
    expect(store.orders.single.kitchenNoticeAt, noon);
    expect(store.orders.single.kitchenNoticeSeenAt, isNull);

    store.role = StaffRole.kitchen;
    await store.acknowledgeKitchenNotice(store.orders.single);
    expect(calls['confirmar_aviso_cocina'], {'p_pedido_id': 1});
  });

  test('Sin la migración explica qué falta', () async {
    final store = connected((request) async {
      if (!request.url.path.startsWith('/rest/v1/rpc/')) return null;
      return http.Response(
        jsonEncode({'code': 'PGRST202', 'message': 'function not found'}),
        404,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    })..role = StaffRole.administrator;

    await expectLater(
      store.notifyKitchen(store.orders.toList()),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'detalle',
          contains('20261128233000'),
        ),
      ),
    );
  });
}
