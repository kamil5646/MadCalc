import 'dart:async';

import 'package:flutter/material.dart';

import '../controllers/madcalc_controller.dart';
import '../services/biuro_service.dart';

/// Okno "Wyślij do zlecenia": lista otwartych zleceń z MAD-MAG Biuro z wyszukiwaniem.
/// Zwraca komunikat do pokazania albo null, gdy anulowano.
Future<String?> showSendToBiuroDialog(BuildContext context, MadCalcController controller) {
  return showDialog<String>(
    context: context,
    builder: (_) => _SendToBiuroDialog(controller: controller),
  );
}

class _SendToBiuroDialog extends StatefulWidget {
  const _SendToBiuroDialog({required this.controller});
  final MadCalcController controller;

  @override
  State<_SendToBiuroDialog> createState() => _SendToBiuroDialogState();
}

class _SendToBiuroDialogState extends State<_SendToBiuroDialog> {
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  List<BiuroJob> _jobs = <BiuroJob>[];
  bool _loading = true;
  bool _sending = false;
  bool _addMaterial = false;
  String? _error;
  bool _needsPairing = false;
  bool _showConnection = false;

  BiuroService get _biuro => widget.controller.biuro;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _biuro.jobs(query: _query.text.trim());
      if (!mounted) return;
      setState(() {
        _jobs = list;
        _needsPairing = false;
      });
    } on BiuroException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _needsPairing = e.needsPairing;
        _jobs = <BiuroJob>[];
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send(BiuroJob job) async {
    setState(() => _sending = true);
    try {
      final msg = await widget.controller.sendToBiuro(job, addMaterial: _addMaterial);
      if (mounted) Navigator.of(context).pop(msg);
    } on BiuroException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Nie udało się wysłać planu do Biura.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Wyślij do zlecenia'),
      content: SizedBox(
        width: 520,
        height: 460,
        child: _showConnection
            ? _ConnectionForm(
                biuro: _biuro,
                onDone: () {
                  setState(() => _showConnection = false);
                  _load();
                },
                onCancel: () => setState(() => _showConnection = false),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _query,
                    autofocus: true,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      hintText: 'Szukaj: klient, numer, adres…',
                    ),
                    onChanged: (_) {
                      _debounce?.cancel();
                      _debounce = Timer(const Duration(milliseconds: 250), _load);
                    },
                  ),
                  CheckboxListTile(
                    value: _addMaterial,
                    onChanged: (v) => setState(() => _addMaterial = v ?? false),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('Dopisz sztangi do „Materiał do kupienia”'),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                    ),
                  Expanded(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _jobs.isEmpty
                            ? Center(
                                child: Text(
                                  _error == null ? 'Brak otwartych zleceń.' : '',
                                  style: theme.textTheme.bodyMedium,
                                ),
                              )
                            : ListView.separated(
                                itemCount: _jobs.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (_, i) {
                                  final j = _jobs[i];
                                  return ListTile(
                                    enabled: !_sending,
                                    title: Text(j.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                    subtitle: Text([j.number, if (j.client.isNotEmpty) j.client].join(' · ')),
                                    trailing: const Icon(Icons.send_rounded),
                                    onTap: () => _send(j),
                                  );
                                },
                              ),
                  ),
                ],
              ),
      ),
      actions: _showConnection
          ? null
          : [
              TextButton(
                onPressed: _sending ? null : () => setState(() => _showConnection = true),
                child: Text(_needsPairing ? 'Połącz z Biurem' : 'Połączenie z Biurem'),
              ),
              TextButton(
                onPressed: _sending ? null : () => Navigator.of(context).pop(),
                child: _sending ? const Text('Wysyłam…') : const Text('Anuluj'),
              ),
            ],
    );
  }
}

class _ConnectionForm extends StatefulWidget {
  const _ConnectionForm({required this.biuro, required this.onDone, required this.onCancel});
  final BiuroService biuro;
  final VoidCallback onDone;
  final VoidCallback onCancel;

  @override
  State<_ConnectionForm> createState() => _ConnectionFormState();
}

class _ConnectionFormState extends State<_ConnectionForm> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _code = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.biuro.url.then((u) {
      if (mounted) _address.text = u.replaceFirst('http://', '');
    });
  }

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_code.text.trim().isEmpty) {
        await widget.biuro.setUrl(_address.text);
      } else {
        await widget.biuro.pair(_address.text, _code.text);
      }
      widget.onDone();
    } on BiuroException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Jeśli MAD-MAG Biuro działa na tym komputerze, zostaw adres 127.0.0.1:8790 i puste pole kodu.\n\n'
          'Dla innego komputera wpisz adres Biura z jego Ustawień (np. 192.168.1.20:8790) '
          'i kod z Biura: Ustawienia → Połącz telefon.',
        ),
        const SizedBox(height: 16),
        TextField(controller: _address, decoration: const InputDecoration(labelText: 'Adres Biura')),
        const SizedBox(height: 8),
        TextField(controller: _code, decoration: const InputDecoration(labelText: 'Kod z Biura (tylko dla innego komputera)')),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        const Spacer(),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: _busy ? null : widget.onCancel, child: const Text('Wróć')),
            const SizedBox(width: 8),
            FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz')),
          ],
        ),
      ],
    );
  }
}
