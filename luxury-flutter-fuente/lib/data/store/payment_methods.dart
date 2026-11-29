part of '../restaurant_store.dart';

extension RestaurantStorePaymentMethods on RestaurantStore {
  static const defaults = [
    PaymentMethod(
      id: 1,
      name: 'Efectivo',
      databaseCode: 'EFECTIVO',
      sortOrder: 1,
    ),
    PaymentMethod(id: 2, name: 'Yape', databaseCode: 'YAPE_PLIN', sortOrder: 2),
    PaymentMethod(id: 3, name: 'Plin', databaseCode: 'YAPE_PLIN', sortOrder: 3),
    PaymentMethod(
      id: 4,
      name: 'Tarjeta',
      databaseCode: 'TARJETA',
      sortOrder: 4,
    ),
  ];

  List<PaymentMethod> get activePaymentMethods =>
      paymentMethods.where((method) => method.active).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  PaymentMethod? paymentMethodByName(String name) =>
      paymentMethods.where((method) => method.name == name).firstOrNull;

  bool isCashPaymentMethod(String name) =>
      paymentMethodByName(name)?.databaseCode == 'EFECTIVO';

  static String databaseCodeForName(String name) => switch (name) {
    'Efectivo' => 'EFECTIVO',
    'Tarjeta' => 'TARJETA',
    'Yape' || 'Plin' || 'Yape / Plin' => 'YAPE_PLIN',
    _ => _paymentCode(name),
  };

  static String _paymentCode(String name) {
    final normalized = name
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (normalized.isEmpty) return 'OTRO';
    return normalized.length > 40 ? normalized.substring(0, 40) : normalized;
  }

  Future<void> savePaymentMethod({
    int? id,
    required String name,
    required bool active,
  }) async {
    final cleanName = name.trim();
    if (cleanName.length < 2 || cleanName.length > 40) {
      throw StateError('El método debe tener entre 2 y 40 caracteres.');
    }
    if (paymentMethods.any(
      (method) =>
          method.name.toLowerCase() == cleanName.toLowerCase() &&
          method.id != id,
    )) {
      throw StateError('Ya existe un método con ese nombre.');
    }
    if (!active &&
        paymentMethods.where((method) => method.active).length <= 1) {
      throw StateError('Debe quedar al menos un método de pago activo.');
    }
    final existing = id == null
        ? null
        : paymentMethods.where((method) => method.id == id).firstOrNull;
    final updated = PaymentMethod(
      id: id ?? _nextId++,
      name: cleanName,
      databaseCode: existing?.databaseCode == 'YAPE_PLIN_PLIN'
          ? 'YAPE_PLIN'
          : existing?.databaseCode ?? _paymentCode(cleanName),
      active: active,
      sortOrder:
          existing?.sortOrder ??
          (paymentMethods.isEmpty
              ? 1
              : paymentMethods
                        .map((method) => method.sortOrder)
                        .reduce(math.max) +
                    1),
    );
    if (isDemo) {
      final index = paymentMethods.indexWhere(
        (method) => method.id == updated.id,
      );
      if (index < 0) {
        paymentMethods.add(updated);
      } else {
        paymentMethods[index] = updated;
      }
      await _persist();
      _publish();
      return;
    }
    final payload = {
      'nombre': updated.name,
      'codigo': updated.databaseCode,
      'activo': updated.active,
      'orden': updated.sortOrder,
    };
    if (id == null) {
      await client!.from('metodos_pago').insert(payload);
    } else {
      await client!.from('metodos_pago').update(payload).eq('id', id);
    }
    await refresh();
  }

  Future<void> deletePaymentMethod(int id) async {
    final method = paymentMethods.where((item) => item.id == id).firstOrNull;
    if (method == null) return;
    if (method.active &&
        paymentMethods.where((item) => item.active).length <= 1) {
      throw StateError('Debe quedar al menos un método de pago activo.');
    }
    if (isDemo) {
      paymentMethods.removeWhere((item) => item.id == id);
      await _persist();
      _publish();
      return;
    }
    await client!.from('metodos_pago').delete().eq('id', id);
    await refresh();
  }
}
