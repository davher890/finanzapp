import 'package:flutter/material.dart';

import '../api/account_state.dart';
import '../api/api_client.dart';
import '../util/format.dart';
import '../widgets/account_picker.dart';
import '../widgets/page.dart';

/// Alta, edición y borrado de cuentas y tarjetas (solo nombre y tipo).
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  final _state = AccountState.instance;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Recarga para tener al día el nº de cargos de cada una.
    _state.load();
  }

  Future<void> _guard(Future<void> Function() action, {String? ok}) async {
    setState(() => _busy = true);
    try {
      await action();
      await _state.load();
      if (mounted && ok != null) showInfo(context, ok);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([Map<String, dynamic>? account]) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _AccountDialog(account: account),
    );
    if (result == null) return;
    final (name, kind) = result;
    if (account == null) {
      await _guard(() async {
        final created = await ApiClient.instance.createAccount(name, kind) as Map<String, dynamic>;
        await _state.select(created['id'] as int);
      }, ok: '${AccountState.kindLabels[kind]} "$name" creada');
    } else {
      await _guard(
        () => ApiClient.instance.updateAccount(account['id'] as int, {'name': name, 'kind': kind}),
        ok: 'Guardado',
      );
    }
  }

  Future<void> _delete(Map<String, dynamic> a) async {
    final count = a['transactions'] as int? ?? 0;
    final label = (AccountState.kindLabels[a['kind']] ?? 'Cuenta').toLowerCase();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Eliminar la $label "${a['name']}"'),
        content: Text(count == 0
            ? 'No tiene cargos. No se puede deshacer.'
            : 'Se eliminarán también sus $count ${count == 1 ? 'cargo' : 'cargos'}. No se puede deshacer.'),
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
    await _guard(() => ApiClient.instance.deleteAccount(a['id'] as int), ok: '"${a['name']}" eliminada');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PageBody(
      title: 'Cuentas y tarjetas',
      subtitle: 'Cada cargo pertenece a una cuenta o tarjeta. Elige arriba a la derecha sobre cuál trabajas.',
      actions: [
        FilledButton.icon(
          onPressed: _busy ? null : () => _edit(),
          icon: const Icon(Icons.add),
          label: const Text('Nueva cuenta o tarjeta'),
        ),
      ],
      child: ListenableBuilder(
        listenable: _state,
        builder: (context, _) {
          if (!_state.loaded) return const Center(child: CircularProgressIndicator());
          if (_state.error != null && _state.accounts.isEmpty) {
            return ErrorRetry(error: _state.error!, onRetry: _state.load);
          }
          if (_state.accounts.isEmpty) {
            return EmptyState(
              icon: Icons.account_balance_wallet_outlined,
              message: 'Aún no tienes ninguna cuenta ni tarjeta.\nCrea una para empezar a apuntar cargos.',
              action: FilledButton.icon(
                onPressed: _busy ? null : () => _edit(),
                icon: const Icon(Icons.add),
                label: const Text('Nueva cuenta o tarjeta'),
              ),
            );
          }
          return Card(
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (final a in _state.accounts) ...[
                ListTile(
                  leading: Icon(accountIcon(a)),
                  title: Text(a['name'] as String),
                  subtitle: Text('${AccountState.kindLabels[a['kind']] ?? a['kind']} · '
                      '${a['transactions'] ?? 0} ${a['transactions'] == 1 ? 'cargo' : 'cargos'}'),
                  selected: a['id'] == _state.selectedId,
                  onTap: _busy ? null : () => _state.select(a['id'] as int),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (a['id'] == _state.selectedId)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Chip(
                          label: const Text('Seleccionada'),
                          visualDensity: VisualDensity.compact,
                          labelStyle: theme.textTheme.labelSmall,
                        ),
                      ),
                    IconButton(
                      tooltip: 'Editar',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: _busy ? null : () => _edit(a),
                    ),
                    IconButton(
                      tooltip: 'Eliminar',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: _busy ? null : () => _delete(a),
                    ),
                  ]),
                ),
                if (a != _state.accounts.last) const Divider(height: 1),
              ],
            ]),
          );
        },
      ),
    );
  }
}

/// Nombre y tipo de una cuenta o tarjeta. Devuelve (nombre, tipo).
class _AccountDialog extends StatefulWidget {
  const _AccountDialog({this.account});
  final Map<String, dynamic>? account;

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  late final _name = TextEditingController(text: widget.account?['name'] as String? ?? '');
  late String _kind = widget.account?['kind'] as String? ?? 'cuenta';
  bool get _kindLocked => ((widget.account?['transactions'] as int?) ?? 0) > 0;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, (name, _kind));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.account == null ? 'Nueva cuenta o tarjeta' : 'Editar ${widget.account!['name']}'),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'cuenta', icon: Icon(Icons.account_balance_outlined), label: Text('Cuenta')),
              ButtonSegment(value: 'tarjeta', icon: Icon(Icons.credit_card), label: Text('Tarjeta')),
            ],
            selected: {_kind},
            // Cuentas y tarjetas guardan los cargos en tablas distintas: con cargos no se puede cambiar el tipo.
            onSelectionChanged: _kindLocked ? null : (v) => setState(() => _kind = v.first),
          ),
          if (_kindLocked)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Tiene cargos: no se puede cambiar el tipo.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: 60,
            decoration: InputDecoration(
              labelText: 'Nombre',
              hintText: _kind == 'tarjeta' ? 'p. ej. Visa del banco' : 'p. ej. Cuenta nómina',
              helperText: _kind == 'tarjeta'
                  ? 'Sin número. En el Excel de una tarjeta los cargos positivos son gastos.'
                  : 'No hace falta el número de cuenta ni de tarjeta.',
              helperMaxLines: 2,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: _name.text.trim().isEmpty ? null : _submit,
          child: Text(widget.account == null ? 'Crear' : 'Guardar'),
        ),
      ],
    );
  }
}
