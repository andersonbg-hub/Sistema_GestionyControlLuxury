part of '../restaurant_store.dart';

/// Avisos a Cocina por pedidos en espera.
extension RestaurantStoreKitchenNotices on RestaurantStore {
  static const kitchenDelay = Duration(minutes: 20);
  static const kitchenNoticeRepeat = Duration(minutes: 5);

  static const _nothingToNotify =
      'No hay pedidos para avisar: ya están listos o se avisaron hace menos de cinco minutos.';

  int minutesSince(DateTime moment) =>
      math.max(0, _now().difference(moment).inMinutes);

  /// Platos de hoy que Cocina todavía tiene pendientes o en preparación.
  Iterable<(OrderLine, DateTime)> _openKitchenLines(RestaurantOrder order) {
    if (order.status == OrderStatus.cancelled || order.pendingSync) {
      return const [];
    }
    final today = limaBusinessDay(_now());
    return [
      for (final line in order.lines)
        if (!isWaiterService(line) &&
            (line.status == OrderStatus.pending ||
                line.status == OrderStatus.preparing))
          if (line.createdAt ?? order.createdAt case final since
              when limaBusinessDay(since) == today)
            (line, since),
    ];
  }

  List<OrderLine> delayedKitchenLines(RestaurantOrder order) {
    final limit = _now().subtract(kitchenDelay);
    return [
      for (final (line, since) in _openKitchenLines(order))
        if (!since.isAfter(limit)) line,
    ];
  }

  /// Pedidos en espera, del más antiguo al más reciente.
  List<RestaurantOrder> get delayedKitchenOrders =>
      orders.where((order) => delayedKitchenLines(order).isNotEmpty).toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  /// Platos cubiertos por el aviso vigente. Un consumo agregado después no
  /// hereda el aviso, y este termina cuando Cocina deja listos los platos.
  List<OrderLine> noticedKitchenLines(RestaurantOrder order) {
    final notice = order.kitchenNoticeAt;
    if (notice == null) return const [];
    return [
      for (final (line, since) in _openKitchenLines(order))
        if (!since.isAfter(notice)) line,
    ];
  }

  bool isKitchenNoticeUnseen(RestaurantOrder order) {
    final notice = order.kitchenNoticeAt;
    final seen = order.kitchenNoticeSeenAt;
    return noticedKitchenLines(order).isNotEmpty &&
        (seen == null || seen.isBefore(notice!));
  }

  bool canNotifyKitchen(RestaurantOrder order) {
    final notice = order.kitchenNoticeAt;
    return delayedKitchenLines(order).isNotEmpty &&
        (notice == null || _now().difference(notice) >= kitchenNoticeRepeat);
  }

  /// Avisos sin confirmar, primero el que más lleva esperando respuesta.
  List<RestaurantOrder> get unseenKitchenNotices =>
      orders.where(isKitchenNoticeUnseen).toList()
        ..sort((a, b) => a.kitchenNoticeAt!.compareTo(b.kitchenNoticeAt!));

  Future<void> notifyKitchen(List<RestaurantOrder> selected) async {
    if (role != StaffRole.administrator && role != StaffRole.manager) {
      throw StateError(
        'Solo Administración o Gerencia pueden avisar a Cocina.',
      );
    }
    final selectedIds = selected.map((order) => order.id).toSet();
    final ids = [
      for (final order in orders)
        if (selectedIds.contains(order.id) && canNotifyKitchen(order)) order.id,
    ];
    if (ids.isEmpty) throw StateError(_nothingToNotify);
    if (_client != null) {
      await _kitchenNoticeCall('avisar_cocina_pedidos', {'p_pedido_ids': ids});
    } else {
      final now = _now();
      for (final (index, order) in orders.indexed.toList()) {
        if (ids.contains(order.id)) {
          orders[index] = order.copyWith(kitchenNoticeAt: now);
        }
      }
      await _persist();
    }
    _recordLocalAudit('Avisar a cocina', 'pedidos', ids.join(', '));
    _publish();
  }

  Future<void> acknowledgeKitchenNotice(RestaurantOrder order) async {
    if (role != StaffRole.kitchen && role != StaffRole.headChef) {
      throw StateError('Solo Cocina puede confirmar el aviso.');
    }
    if (_client != null) {
      await _kitchenNoticeCall('confirmar_aviso_cocina', {
        'p_pedido_id': order.id,
      });
    } else {
      final index = orders.indexWhere((item) => item.id == order.id);
      if (index < 0) throw StateError('El pedido ya no está disponible.');
      orders[index] = orders[index].copyWith(kitchenNoticeSeenAt: _now());
      await _persist();
    }
    _publish();
  }

  Future<void> _kitchenNoticeCall(
    String function,
    Map<String, dynamic> params,
  ) async {
    try {
      await _client!.rpc(function, params: params);
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      throw StateError(
        'Falta aplicar en Supabase la migración 20261128233000 de avisos a Cocina.',
      );
    }
    await _loadRemoteData();
  }
}
