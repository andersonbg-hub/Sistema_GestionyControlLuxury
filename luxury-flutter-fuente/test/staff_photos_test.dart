import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:luxury_app/data/restaurant_store.dart';
import 'package:luxury_app/models/models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Una cuenta operativa solo recibe su propia fila de usuarios.
  const waiter = StaffMember(
    id: '00000000-0000-4000-8000-000000000021',
    name: 'Mesero - Anderson',
    email: 'anderson@example.com',
    role: StaffRole.waiter,
  );

  /// Foto que resuelve la app cuando Storage deja listar [objects].
  Future<String> photoFor(List<String> objects) async {
    final client = SupabaseClient(
      'https://test.supabase.co',
      'sb_publishable_test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        expect(request.url.path, '/storage/v1/object/list/employee-profiles');
        final prefix = jsonDecode(request.body)['prefix'] as String;
        final names = {
          for (final object in objects)
            if (prefix.isEmpty)
              object.split('/').first
            else if (object.startsWith('$prefix/'))
              object.substring(prefix.length + 1),
        };
        return http.Response(
          jsonEncode([
            for (final name in names) {'name': name},
          ]),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    final store = RestaurantStore(client: client)..role = StaffRole.waiter;
    addTearDown(() async {
      store.dispose();
      await client.dispose();
    });
    final resolved = await store.resolveStaffStoragePhotos(const [waiter]);
    return resolved.single.photoPath;
  }

  test('La cuenta propia usa la foto de la carpeta con su nombre', () async {
    expect(
      await photoFor([
        'cajero-luis/perfil.jpeg',
        'mesero-anderson/perfil.jpeg',
      ]),
      'mesero-anderson/perfil.jpeg',
    );
  });

  test('Sin permiso para listar Storage la cuenta queda sin foto', () async {
    expect(await photoFor(const []), isEmpty);
  });
}
