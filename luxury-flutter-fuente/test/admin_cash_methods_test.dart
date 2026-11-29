import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:luxury_app/core/app_widgets.dart';
import 'package:luxury_app/data/restaurant_store.dart';
import 'package:luxury_app/models/models.dart';
import 'package:luxury_app/views/admin/dashboard_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Control de caja muestra los métodos de pago del día del cajero',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final today = limaBusinessDay(
        DateTime.now(),
      ).add(const Duration(hours: 5, minutes: 1));
      var shiftQueries = 0;
      final client = SupabaseClient(
        'https://test.supabase.co',
        'sb_publishable_test',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          var rows = <Map<String, Object?>>[];
          if (request.url.path == '/rest/v1/turnos_caja') {
            shiftQueries++;
            rows = [
              {
                'id': 10,
                'abierto_en': today.toIso8601String(),
                'cerrado_en': null,
                'monto_apertura': 0,
                'monto_cierre': 0,
              },
            ];
          }
          return http.Response(
            jsonEncode(rows),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      final store = RestaurantStore(client: client)
        ..role = StaffRole.administrator;
      addTearDown(() {
        store.dispose();
        // Esperar este cierre bloquea la prueba: sus tareas nacieron bajo el
        // reloj falso, que ya no avanza al terminar.
        unawaited(client.dispose());
      });

      final yesterday = today.subtract(const Duration(days: 1));
      PaymentEntry payment(
        String method,
        double amount, {
        String cashierId = 'caja-a',
        DateTime? at,
      }) => PaymentEntry(
        method: method,
        amount: amount,
        createdAt: at ?? today,
        cashierId: cashierId,
      );
      store.staff
        ..clear()
        ..addAll(const [
          StaffMember(
            id: 'caja-a',
            name: 'Cajera A',
            email: 'a@example.com',
            role: StaffRole.cashier,
          ),
          StaffMember(
            id: 'caja-b',
            name: 'Cajero B',
            email: 'b@example.com',
            role: StaffRole.cashier,
          ),
        ]);
      store.orders
        ..clear()
        ..add(
          RestaurantOrder(
            id: 501,
            tableId: 1,
            tableNumber: 1,
            createdAt: today,
            lines: const [
              OrderLine(
                menuItemId: 1,
                name: 'Plato',
                quantity: 1,
                unitPrice: 300,
              ),
            ],
            payments: [
              payment('Efectivo', 10),
              payment('Yape', 25),
              payment('Yape', 5),
              payment('Tarjeta', 20),
              payment('Tarjeta', 99, at: yesterday),
              payment('Plin', 47, cashierId: 'caja-b'),
            ],
          ),
        );

      // La respuesta simulada se resuelve fuera del reloj falso de la prueba.
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 400));
        }
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AdminScreen(store: store)),
        ),
      );
      await settle();
      tester
          .widget<LuxurySideMenu>(find.byType(LuxurySideMenu))
          .onDestinationSelected(7);
      await settle();
      expect(find.text('Métodos de pago del día'), findsNothing);

      Future<void> choose(String name) async {
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await settle();
        await tester.tap(find.text(name).last);
        await settle();
      }

      Finder amountFor(String method, String amount) => find.descendant(
        of: find.widgetWithText(ResponsiveListTile, method),
        matching: find.text(amount),
      );

      await choose('Cajera A');
      expect(find.text('Turno abierto'), findsOneWidget);
      expect(find.text('Métodos de pago del día'), findsOneWidget);
      // La cabecera no lleva botón de recarga; elegir otra vez al cajero
      // vuelve a consultar su turno.
      expect(find.byIcon(Icons.refresh), findsNothing);
      final queriesBefore = shiftQueries;
      await choose('Cajera A');
      expect(shiftQueries, greaterThan(queriesBefore));
      expect(amountFor('Yape', 'S/ 30.00'), findsOneWidget);
      expect(amountFor('Tarjeta', 'S/ 20.00'), findsOneWidget);
      expect(amountFor('Efectivo', 'S/ 10.00'), findsOneWidget);
      expect(find.text('Plin'), findsNothing);
      // De mayor a menor, como en la vista de Caja.
      expect(
        tester.getTopLeft(find.text('Yape')).dy,
        lessThan(tester.getTopLeft(find.text('Tarjeta')).dy),
      );

      await choose('Cajero B');
      expect(amountFor('Plin', 'S/ 47.00'), findsOneWidget);
      expect(find.text('Yape'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
