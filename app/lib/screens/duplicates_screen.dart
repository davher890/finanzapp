import 'package:flutter/material.dart';

import '../api/account_state.dart';
import '../api/api_client.dart';
import '../util/format.dart';
import '../widgets/page.dart';

/// Cargos sospechosos de estar duplicados: mismo importe y mismo signo en la cuenta seleccionada.
class DuplicatesScreen extends StatefulWidget {
  const DuplicatesScreen({super.key});

  @override
  State<DuplicatesScreen> createState() => _DuplicatesScreenState();
}

class _DuplicatesScreenState extends State<DuplicatesScreen> {
  /// Ventanas de fechas: días máximos entre cargos del mismo grupo (null = cualquier fecha).
  static const _windows = <(int?, String)>[
    (0, 'El mismo día'),
    (3, 'Hasta 3 días'),
    (7, 'Hasta 7 días'),
    (null, 'Cualquier fecha'),
  ];

  int? _days = 3;
  Map<String, dynamic>? _data;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await ApiClient.instance.duplicates(days: _days);
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _setWindow(int? days) {
    setState(() {
      _days = days;
      _data = null;
    });
    _load();
  }

  Future<void> _delete(Map<String, dynamic> t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar cargo'),
        content: Text('Se eliminará el cargo "${t['movement']}" del ${dateLabel(t['date'] as String)} '
            'por ${money(toDouble(t['amount']))}. No se puede deshacer.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await ApiClient.instance.deleteTransaction(t['id'] as int);
      await _load();
      if (mounted) showInfo(context, 'Cargo eliminado');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return PageBody(
      title: 'Posibles duplicados',
      subtitle: AccountState.instance.selected?['kind'] == 'tarjeta'
          ? 'Cargos de ${selectedAccountLabel()} con el mismo importe y el mismo signo. '
              'Revisa cada grupo y elimina los que sobren.'
          : 'Cargos de ${selectedAccountLabel()} con el mismo importe, el mismo signo y el mismo saldo '
              '(con saldo distinto no son el mismo cargo). Revisa cada grupo y elimina los que sobren.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('Fechas:', style: Theme.of(context).textTheme.bodyMedium),
          for (final (days, label) in _windows)
            ChoiceChip(
              label: Text(label),
              selected: _days == days,
              onSelected: _busy ? null : (_) => _setWindow(days),
            ),
        ]),
        const SizedBox(height: 4),
        Text(
          _days == null
              ? 'Con "Cualquier fecha" aparecen también los pagos que se repiten cada mes (suscripciones, recibos).'
              : 'Solo se agrupan los cargos que están a como mucho ${_days == 0 ? '0 días (el mismo día)' : '$_days días'} uno de otro.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        if (_error != null)
          ErrorRetry(error: _error!, onRetry: _load)
        else if (d == null)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
        else if ((d['groups'] as int) == 0)
          const EmptyState(icon: Icons.verified_outlined, message: 'No hay cargos sospechosos de estar duplicados.')
        else ...[
          CardGrid(minWidth: 180, children: [
            StatCard(label: 'Grupos', value: '${d['groups']}', icon: Icons.content_copy),
            StatCard(label: 'Cargos implicados', value: '${d['transactions']}', icon: Icons.receipt_long),
          ]),
          const SizedBox(height: 20),
          for (final g in (d['items'] as List).cast<Map<String, dynamic>>()) ...[
            _GroupCard(group: g, enabled: !_busy, onDelete: _delete),
            const SizedBox(height: 12),
          ],
        ],
      ]),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group, required this.enabled, required this.onDelete});
  final Map<String, dynamic> group;
  final bool enabled;
  final void Function(Map<String, dynamic>) onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amount = toDouble(group['amount']);
    final from = dateLabel(group['from'] as String);
    final to = dateLabel(group['to'] as String);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: theme.colorScheme.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            Text(money(amount),
                style: theme.textTheme.titleMedium
                    ?.copyWith(color: amountColor(context, amount), fontWeight: FontWeight.w600)),
            const SizedBox(width: 12),
            Expanded(
              child: Text('${group['count']} cargos · ${from == to ? from : '$from – $to'}',
                  style: theme.textTheme.bodyMedium),
            ),
          ]),
        ),
        for (final t in (group['transactions'] as List).cast<Map<String, dynamic>>())
          ListTile(
            dense: true,
            title: Text(t['movement'] as String),
            subtitle: Text([
              dateLabel(t['date'] as String),
              t['category'] ?? 'OTROS',
              if (t['details'] != null) t['details'],
              if (t['balance'] != null) 'saldo ${money(toDouble(t['balance']))}',
            ].join(' · ')),
            trailing: IconButton(
              tooltip: 'Eliminar cargo',
              icon: const Icon(Icons.delete_outline),
              onPressed: enabled ? () => onDelete(t) : null,
            ),
          ),
      ]),
    );
  }
}
