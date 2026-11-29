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

  /// Nombres con los que la app muestra los pagos guardados con [codes],
  /// cuando solo ve los métodos de [methods] (nombre y código).
  Future<List<String>> labelsFor(
    List<String> codes, {
    required Map<String, String> methods,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final client = SupabaseClient(
      'https://test.supabase.co',
      'sb_publishable_test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        final Object body = switch (request.url.path) {
          '/rest/v1/metodos_pago' => [
            for (final (index, method) in methods.entries.indexed)
              {
                'id': index + 1,
                'nombre': method.key,
                'codigo': method.value,
                'orden': index,
              },
          ],
          '/rest/v1/pedidos' => [
            {
              'id': 1,
              'estado': 'PENDIENTE',
              'creado_en': '2026-11-28T15:00:00Z',
            },
          ],
          '/rest/v1/pagos' => [
            for (final code in codes)
              {
                'pedido_id': 1,
                'metodo': code,
                'monto': 10,
                'creado_en': '2026-11-28T15:00:00Z',
              },
          ],
          _ => const [],
        };
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    final store = RestaurantStore(client: client)..role = StaffRole.cashier;
    addTearDown(() async {
      store.dispose();
      await client.dispose();
    });
    await store.refresh();
    return [for (final payment in store.orders.single.payments) payment.method];
  }

  test('Un código sin método visible no se cuenta como Efectivo', () async {
    expect(await labelsFor(['SIP'], methods: {'Efectivo': 'EFECTIVO'}), [
      'SIP',
    ]);
  });

  test(
    'Los códigos conocidos conservan su nombre sin método visible',
    () async {
      expect(
        await labelsFor(
          ['EFECTIVO', 'YAPE_PLIN', 'PLIN', 'TARJETA'],
          methods: {'Otro': 'OTRO'},
        ),
        ['Efectivo', 'Yape / Plin', 'Plin', 'Tarjeta'],
      );
    },
  );

  test('Plin con código propio se distingue de Yape', () async {
    expect(
      await labelsFor(
        ['YAPE_PLIN', 'PLIN'],
        methods: {'Yape': 'YAPE_PLIN', 'Plin': 'PLIN'},
      ),
      ['Yape', 'Plin'],
    );
  });
}
