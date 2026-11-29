import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_widgets.dart';
import '../../core/receipt_pdf.dart';
import '../../data/restaurant_store.dart';
import '../../models/models.dart';

part 'pages/outstanding_accounts_view.dart';
part 'pages/receipts_view.dart';
part 'pages/shift_view.dart';
part 'pages/activity_view.dart';

class CashierScreen extends StatefulWidget {
  const CashierScreen({super.key, required this.store});
  final RestaurantStore store;

  @override
  State<CashierScreen> createState() => _CashierScreenState();
}

typedef _PaymentConfirmation = ({double amount, double change, String method});

class _SplitItemsDialog extends StatefulWidget {
  const _SplitItemsDialog({required this.order});

  final RestaurantOrder order;

  @override
  State<_SplitItemsDialog> createState() => _SplitItemsDialogState();
}

class _SplitItemsDialogState extends State<_SplitItemsDialog> {
  final selected = <int, int>{};

  double get total => widget.order.lines.fold<double>(
    0,
    (sum, line) =>
        sum +
        (selected[line.id ?? widget.order.lines.indexOf(line)] ?? 0) *
            line.unitPrice,
  );

  @override
  Widget build(BuildContext context) {
    final lines = widget.order.lines.indexed
        .where((entry) => entry.$2.pendingQuantity > 0)
        .toList();
    return AlertDialog(
      title: Text('Dividir cuenta · Pedido #${widget.order.id}'),
      content: SizedBox(
        width: 470,
        child: lines.isEmpty
            ? const Text('No quedan productos pendientes por cobrar.')
            : ListView.separated(
                shrinkWrap: true,
                itemCount: lines.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, position) {
                  final (index, line) = lines[position];
                  final key = line.id ?? index;
                  final value = selected[key] ?? 0;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Checkbox(
                      value: value > 0,
                      onChanged: (checked) => setState(() {
                        if (checked == true) {
                          selected[key] = 1;
                        } else {
                          selected.remove(key);
                        }
                      }),
                    ),
                    title: Text(line.name),
                    subtitle: Text(
                      '${line.pendingQuantity} pendientes · ${money(line.unitPrice)} c/u',
                    ),
                    trailing: value == 0
                        ? null
                        : DropdownButton<int>(
                            value: value,
                            items: [
                              for (
                                var quantity = 1;
                                quantity <= line.pendingQuantity;
                                quantity++
                              )
                                DropdownMenuItem(
                                  value: quantity,
                                  child: Text('$quantity'),
                                ),
                            ],
                            onChanged: (quantity) => setState(
                              () => selected[key] = quantity ?? value,
                            ),
                          ),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: selected.isEmpty
              ? null
              : () => Navigator.pop(context, Map<int, int>.of(selected)),
          child: Text('Continuar · ${money(total)}'),
        ),
      ],
    );
  }
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({
    required this.order,
    required this.store,
    this.splitAllocations,
  });
  final RestaurantOrder order;
  final RestaurantStore store;
  final Map<int, int>? splitAllocations;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late RestaurantOrder order;
  late final TextEditingController amount;
  late final TextEditingController received;
  final reference = TextEditingController();
  late String selectedMethod;
  bool earlyPaymentConfirmed = false;
  bool splitBill = false;
  late int splitDiners;
  bool saving = false;
  bool paymentNotConfirmed = false;
  String? paymentError;
  String? confirmedAbono;

  bool get isCash => widget.store.isCashPaymentMethod(selectedMethod);
  bool get isProductSplit => widget.splitAllocations != null;
  int get selectedAmountCents => widget.order.lines.fold<int>(
    0,
    (sum, line) =>
        sum +
        ((widget.splitAllocations?[line.id ??
                        widget.order.lines.indexOf(line)] ??
                    0) *
                line.unitPrice *
                100)
            .round(),
  );
  bool get requiresEarlyConfirmation =>
      widget.store.kitchenPreparationPending(order);

  int get balanceCents =>
      isProductSplit ? selectedAmountCents : (order.balance * 100).round();

  double get splitAmount =>
      splitDiners <= 1 ? order.balance : order.balance / splitDiners;

  void _applySplitSuggestion() {
    final suggested = splitAmount.toStringAsFixed(2);
    amount.text = suggested;
    received.text = suggested;
  }

  int? get receivedCents {
    final input = received.text.trim();
    if (!RegExp(r'^\d+(?:[.,]\d{1,2})?$').hasMatch(input)) return null;
    final value = double.tryParse(input.replaceAll(',', '.'));
    return value == null || !value.isFinite || value > 9999999999
        ? null
        : (value * 100).round();
  }

  @override
  void initState() {
    super.initState();
    order = widget.order;
    selectedMethod =
        widget.store.activePaymentMethods.firstOrNull?.name ?? 'Efectivo';
    splitDiners = order.diners.clamp(1, 99).toInt();
    amount = TextEditingController(
      text: (isProductSplit ? selectedAmountCents / 100 : order.balance)
          .toStringAsFixed(2),
    );
    received = TextEditingController(text: amount.text);
  }

  @override
  void dispose() {
    amount.dispose();
    received.dispose();
    reference.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final tendered = receivedCents;
    if (saving ||
        paymentNotConfirmed ||
        tendered == null ||
        tendered <= 0 ||
        balanceCents <= 0) {
      return;
    }
    if (!isCash && tendered > balanceCents) {
      setState(
        () => paymentError = 'El importe recibido supera el saldo pendiente.',
      );
      return;
    }
    final applied = tendered < balanceCents ? tendered : balanceCents;
    setState(() {
      saving = true;
      paymentError = null;
    });
    try {
      await showBlockingProgress(
        context,
        label: 'Registrando pago…',
        action: isProductSplit
            ? () => widget.store.recordSplitPayment(
                order: order,
                quantitiesByLine: widget.splitAllocations!,
                method: selectedMethod,
                cashReceived: isCash ? tendered / 100 : null,
                reference: reference.text,
                earlyPaymentConfirmed: earlyPaymentConfirmed,
              )
            : () => widget.store.recordPayment(
                order: order,
                method: selectedMethod,
                amount: applied / 100,
                cashReceived: isCash ? tendered / 100 : null,
                reference: reference.text,
                earlyPaymentConfirmed: earlyPaymentConfirmed,
              ),
      );
      if (!mounted) return;
      final updated = widget.store.orders
          .where((item) => item.id == order.id)
          .firstOrNull;
      if (updated == null) {
        Navigator.pop(context);
        return;
      }
      if (isProductSplit || updated.balance <= .001) {
        Navigator.pop(context, (
          amount: applied / 100,
          change: isCash ? (tendered - applied) / 100 : 0.0,
          method: selectedMethod,
        ));
        return;
      }
      setState(() {
        order = updated;
        confirmedAbono =
            'Abono registrado · ${money(applied / 100)} · $selectedMethod';
        if (splitBill) {
          _applySplitSuggestion();
        } else {
          amount.text = order.balance.toStringAsFixed(2);
          received.clear();
        }
        reference.clear();
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          paymentNotConfirmed = error is PaymentNotConfirmed;
          paymentError = formatErrorMessage(error);
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tendered = receivedCents ?? 0;
    final outstanding = tendered < balanceCents ? balanceCents - tendered : 0;
    final change = isCash && tendered > balanceCents
        ? tendered - balanceCents
        : 0;
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        scrollable: true,
        title: Text('Cobrar · Pedido #${order.id}'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isProductSplit
                    ? 'Cuenta parcial · ${money(selectedAmountCents / 100)}'
                    : 'Total ${money(order.total)} · Pagado ${money(order.paid)}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (requiresEarlyConfirmation) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: earlyPaymentConfirmed,
                  onChanged: saving
                      ? null
                      : (value) => setState(
                          () => earlyPaymentConfirmed = value ?? false,
                        ),
                  title: const Text(
                    'El cliente solicita pagar antes de terminar la preparación',
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
              if (!isProductSplit && order.diners > 1) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: splitBill,
                  onChanged: saving
                      ? null
                      : (value) => setState(() {
                          splitBill = value;
                          if (splitBill) {
                            _applySplitSuggestion();
                          } else {
                            amount.text = order.balance.toStringAsFixed(2);
                            received.text = amount.text;
                          }
                        }),
                  title: const Text('Dividir cuenta entre comensales'),
                  subtitle: Text(
                    'Pedido registrado para ${order.diners} comensales',
                  ),
                ),
                if (splitBill)
                  DropdownButtonFormField<int>(
                    key: const ValueKey('split-diners-field'),
                    initialValue: splitDiners,
                    decoration: const InputDecoration(
                      labelText: 'Comensales que pagan ahora',
                    ),
                    items: [
                      for (var count = 1; count <= order.diners; count++)
                        DropdownMenuItem(
                          value: count,
                          child: Text(
                            '$count ${count == 1 ? 'comensal' : 'comensales'}',
                          ),
                        ),
                    ],
                    onChanged: saving
                        ? null
                        : (value) => setState(() {
                            splitDiners = value ?? splitDiners;
                            _applySplitSuggestion();
                          }),
                  ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: selectedMethod,
                decoration: const InputDecoration(labelText: 'Método de pago'),
                items: widget.store.activePaymentMethods
                    .map(
                      (method) => DropdownMenuItem(
                        value: method.name,
                        child: Text(method.name),
                      ),
                    )
                    .toList(),
                onChanged: saving
                    ? null
                    : (value) => setState(() {
                        selectedMethod = value ?? selectedMethod;
                        received.text = amount.text;
                        reference.clear();
                        paymentError = null;
                      }),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('payment-amount-field'),
                controller: amount,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'Monto a registrar',
                  prefixText: 'S/ ',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('payment-received-field'),
                controller: received,
                enabled: !saving,
                autofocus: true,
                inputFormatters: [
                  TextInputFormatter.withFunction(
                    (oldValue, newValue) =>
                        RegExp(
                          r'^\d{0,10}(?:[.,]\d{0,2})?$',
                        ).hasMatch(newValue.text)
                        ? newValue
                        : oldValue,
                  ),
                ],
                onChanged: (_) => setState(() => paymentError = null),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: isCash ? 'Efectivo recibido' : 'Importe recibido',
                  prefixText: 'S/ ',
                ),
              ),
              if (!isCash) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: reference,
                  onChanged: (_) => setState(() => paymentError = null),
                  enabled: !saving,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9-]')),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'N.º de operación / referencia',
                  ),
                ),
              ],
              const SizedBox(height: 8),
              if (isCash)
                AnimatedSwitcher(
                  duration: luxuryDuration(context, 200),
                  child: Text(
                    'Vuelto: ${money(change / 100)}',
                    key: ValueKey(change),
                  ),
                ),
              Text('Saldo después del pago: ${money(outstanding / 100)}'),
              AnimatedSize(
                duration: luxuryDuration(context, 190),
                alignment: Alignment.topLeft,
                child: confirmedAbono == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.check_circle_outline,
                              size: 19,
                              color: luxuryPaletteGreenText,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(confirmedAbono!)),
                          ],
                        ),
                      ),
              ),
              if (paymentError != null)
                Text(paymentError!, style: const TextStyle(color: luxuryRed)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: Text(
              order.paid > 0 || paymentNotConfirmed
                  ? 'Cerrar ventana'
                  : 'Cancelar',
            ),
          ),
          FilledButton(
            onPressed:
                !saving &&
                    !paymentNotConfirmed &&
                    tendered > 0 &&
                    (isCash || reference.text.trim().isNotEmpty) &&
                    (!requiresEarlyConfirmation || earlyPaymentConfirmed)
                ? _submit
                : null,
            child: OperationLabel(
              loading: saving,
              label: saving
                  ? 'Registrando…'
                  : outstanding > 0
                  ? 'Registrar abono'
                  : 'Confirmar pago',
            ),
          ),
        ],
      ),
    );
  }
}

class _CashierScreenState extends State<CashierScreen>
    with OperationProgress<CashierScreen> {
  int page = 0;
  DateTime? _previousAccountsDay;
  String _accountQuery = '';
  final _reviewedAccounts = <int>{};
  DateTimeRange? activityRange;
  DateTimeRange? receiptRange;
  static const _labels = [
    'Cuentas por cobrar',
    'Notas de venta',
    'Arqueo de caja',
    'Actividad',
  ];
  static const _icons = [
    Icons.payments_outlined,
    Icons.receipt_long,
    Icons.point_of_sale,
    Icons.history,
  ];
  RestaurantStore get store => widget.store;
  void _setState(VoidCallback update) => setState(update);

  Future<void> _run(
    Future<void> Function() action, {
    String label = 'Procesando…',
  }) => runOperation(action, label: label);

  Future<void> _collect(RestaurantOrder order) async {
    if (_reviewedAccounts.add(order.id)) setState(() {});
    if (!store.shiftOpen) {
      setState(() => page = 2);
      await showResultDialog(
        context,
        success: false,
        message:
            'Solicita a Administración que abra tu turno antes de registrar pagos.',
      );
      return;
    }
    final payment = await showLuxuryDialog<_PaymentConfirmation>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PaymentDialog(order: order, store: store),
    );
    if (!mounted) return;
    setState(() {});
    if (payment != null) {
      await showResultDialog(
        context,
        success: true,
        title: 'Cuenta pagada',
        message:
            '${money(payment.amount)} · ${payment.method}'
            '${payment.change > 0 ? '\nVuelto: ${money(payment.change)}' : ''}',
      );
    }
  }

  Future<void> _splitOrder(RestaurantOrder order) async {
    if (!store.shiftOpen) {
      setState(() => page = 2);
      await showResultDialog(
        context,
        success: false,
        message: 'Solicita a Administración que abra tu turno antes de cobrar.',
      );
      return;
    }
    final selection = await showLuxuryDialog<Map<int, int>>(
      context: context,
      builder: (context) => _SplitItemsDialog(order: order),
    );
    if (!mounted || selection == null || selection.isEmpty) return;
    final payment = await showLuxuryDialog<_PaymentConfirmation>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PaymentDialog(
        order: order,
        store: store,
        splitAllocations: selection,
      ),
    );
    if (!mounted || payment == null) return;
    setState(() {});
    await showResultDialog(
      context,
      success: true,
      title: 'Cuenta parcial pagada',
      message:
          '${money(payment.amount)} · ${payment.method}'
          '${payment.change > 0 ? '\nVuelto: ${money(payment.change)}' : ''}',
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final narrow = constraints.maxWidth < 760;
      final businessDay = limaBusinessDay(DateTime.now());
      final body = switch (page) {
        0 => _accounts(businessDay),
        1 => _receipts(),
        2 => _shift(businessDay),
        _ => _activity(),
      };
      return Scaffold(
        body: Row(
          children: [
            if (!narrow) ...[
              LuxurySideMenu(
                entries: const [
                  LuxuryMenuEntry(
                    label: 'Cuentas por cobrar',
                    icon: Icons.payments_outlined,
                  ),
                  LuxuryMenuEntry(
                    label: 'Notas de venta',
                    icon: Icons.receipt_long,
                  ),
                  LuxuryMenuEntry(
                    label: 'Arqueo de caja',
                    icon: Icons.point_of_sale,
                  ),
                  LuxuryMenuEntry(label: 'Actividad', icon: Icons.history),
                ],
                selectedIndex: page,
                showBrand: true,
                onDestinationSelected: (value) => setState(() => page = value),
              ),
            ],
            Expanded(
              child: PinnedHeaderHost(
                section: page,
                child: SectionTransition(section: page, child: body),
              ),
            ),
          ],
        ),
        bottomNavigationBar: narrow
            ? NavigationBar(
                selectedIndex: page,
                onDestinationSelected: (value) => setState(() => page = value),
                destinations: List.generate(
                  _labels.length,
                  (index) => NavigationDestination(
                    icon: Icon(_icons[index]),
                    label: _labels[index],
                  ),
                ),
              )
            : null,
      );
    },
  );
}
