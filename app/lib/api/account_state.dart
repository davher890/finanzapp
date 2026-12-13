import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';

/// Cuentas y tarjetas del usuario y cuál está seleccionada (se recuerda entre sesiones).
/// Al cambiar la selección, ApiClient envía la nueva cuenta en todas las peticiones.
class AccountState extends ChangeNotifier {
  AccountState._();
  static final AccountState instance = AccountState._();

  static const _prefsKey = 'finanzapp.account';
  static const kindLabels = {'cuenta': 'Cuenta', 'tarjeta': 'Tarjeta'};

  List<Map<String, dynamic>> _accounts = const [];
  List<Map<String, dynamic>> get accounts => _accounts;
  int? _selectedId;
  int? get selectedId => _selectedId;
  Map<String, dynamic>? get selected =>
      _selectedId == null ? null : _accounts.where((a) => a['id'] == _selectedId).firstOrNull;
  bool _loaded = false;
  bool get loaded => _loaded;
  Object? _error;
  Object? get error => _error;

  /// Carga las cuentas y mantiene la seleccionada si sigue existiendo (si no, la primera).
  Future<void> load() async {
    try {
      _accounts = (await ApiClient.instance.accounts()).cast<Map<String, dynamic>>();
      _error = null;
    } catch (e) {
      _error = e;
    }
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final wanted = _selectedId ?? prefs.getInt(_prefsKey);
    final keep = _accounts.any((a) => a['id'] == wanted);
    await _apply(keep ? wanted : (_accounts.isEmpty ? null : _accounts.first['id'] as int));
  }

  Future<void> select(int id) => _apply(id);

  Future<void> _apply(int? id) async {
    _selectedId = id;
    ApiClient.instance.accountId = id;
    final prefs = await SharedPreferences.getInstance();
    if (id == null) {
      await prefs.remove(_prefsKey);
    } else {
      await prefs.setInt(_prefsKey, id);
    }
    notifyListeners();
  }

  /// Al entrar en la app (p. ej. tras cambiar de usuario): olvida lo cargado, pero no la última
  /// cuenta elegida, que load() recupera si sigue siendo del usuario.
  void reset() {
    _accounts = const [];
    _loaded = false;
    _error = null;
    _selectedId = null;
    ApiClient.instance.accountId = null;
  }
}
