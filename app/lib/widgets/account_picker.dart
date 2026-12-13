import 'package:flutter/material.dart';

import '../api/account_state.dart';

IconData accountIcon(Map<String, dynamic>? a) =>
    a?['kind'] == 'tarjeta' ? Icons.credit_card : Icons.account_balance_outlined;

/// Selector de cuenta o tarjeta (arriba a la derecha). [onManage] abre la pantalla de cuentas.
class AccountPicker extends StatelessWidget {
  const AccountPicker({super.key, required this.onManage});
  final VoidCallback onManage;

  static const _manage = -1;

  @override
  Widget build(BuildContext context) {
    final state = AccountState.instance;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final current = state.selected;
        if (state.loaded && state.accounts.isEmpty) {
          return TextButton.icon(
            onPressed: onManage,
            icon: const Icon(Icons.add),
            label: const Text('Crear cuenta o tarjeta'),
          );
        }
        return PopupMenuButton<int>(
          tooltip: 'Cambiar de cuenta o tarjeta',
          position: PopupMenuPosition.under,
          onSelected: (id) => id == _manage ? onManage() : state.select(id),
          itemBuilder: (context) => [
            for (final a in state.accounts)
              PopupMenuItem(
                value: a['id'] as int,
                child: Row(children: [
                  Icon(accountIcon(a), size: 20),
                  const SizedBox(width: 12),
                  Expanded(child: Text(a['name'] as String)),
                  if (a['id'] == state.selectedId) const Icon(Icons.check, size: 18),
                ]),
              ),
            const PopupMenuDivider(),
            const PopupMenuItem(
              value: _manage,
              child: Row(children: [
                Icon(Icons.settings_outlined, size: 20),
                SizedBox(width: 12),
                Text('Gestionar cuentas y tarjetas'),
              ]),
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(accountIcon(current), size: 20),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  current?['name'] as String? ?? '…',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              const Icon(Icons.arrow_drop_down),
            ]),
          ),
        );
      },
    );
  }
}
