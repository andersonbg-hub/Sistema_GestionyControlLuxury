part of '../dashboard_screen.dart';

extension _AdminPaymentMethodsView on _AdminScreenState {
  Future<void> _editPaymentMethod([PaymentMethod? method]) async {
    final controller = TextEditingController(text: method?.name ?? '');
    var active = method?.active ?? true;
    final result = await showLuxuryDialog<(String, bool)?>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            method == null ? 'Agregar método de pago' : 'Editar método de pago',
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  maxLength: 40,
                  decoration: const InputDecoration(
                    labelText: 'Nombre del método',
                    hintText: 'Ej. SIP Billetera',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: active,
                  title: const Text('Disponible en Caja'),
                  onChanged: (value) => setDialogState(() => active = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, (controller.text, active)),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    await _run(
      () => store.savePaymentMethod(
        id: method?.id,
        name: result.$1,
        active: result.$2,
      ),
      label: 'Guardando método…',
    );
  }

  Widget _paymentMethodsPage() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionTitle(
        title: 'Métodos de pago',
        subtitle: 'Configura los métodos disponibles para Caja',
      ),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton.icon(
          onPressed: () => _editPaymentMethod(),
          icon: const Icon(Icons.add),
          label: const Text('Agregar método'),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Column(
          children: [
            for (final method
                in store.paymentMethods
                  ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
              ListTile(
                leading: CircleAvatar(
                  child: Icon(
                    method.active ? Icons.payments_outlined : Icons.block,
                  ),
                ),
                title: Text(method.name),
                subtitle: Text(
                  method.active ? 'Disponible en Caja' : 'Desactivado',
                ),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: 'Editar',
                      onPressed: () => _editPaymentMethod(method),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                    IconButton(
                      tooltip: 'Eliminar',
                      onPressed: () => _run(
                        () => store.deletePaymentMethod(method.id),
                        label: 'Eliminando método…',
                      ),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      const Text(
        'Los pagos ya registrados conservan su método original. Los nuevos cobros usarán únicamente los métodos activos.',
      ),
    ],
  );
}
