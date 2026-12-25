import 'package:material_ui/material_ui.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../services/kindle_sender.dart';
import '../../../utils/app_snack.dart';
import 'section_header.dart';
import 'settings_card.dart';

/// Settings entry for Send-to-Kindle. Shows whether SMTP is configured
/// and opens a small form. The config lives in SecureStorage (see
/// [KindleSender]); this widget never holds the password in state
/// longer than the edit session.
class KindleSection extends StatefulWidget {
  const KindleSection({super.key});

  @override
  State<KindleSection> createState() => _KindleSectionState();
}

class _KindleSectionState extends State<KindleSection> {
  KindleConfig? _config;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final c = await KindleSender.load();
    if (mounted) setState(() => _config = c);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final c = _config;
    final configured = c?.isComplete ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        SectionHeader(
            icon: Icons.markunread_mailbox_outlined, title: t.kindleTitle),
        SettingsCard(
          child: ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(t.kindleTitle),
            subtitle: Text(
              configured ? c!.kindleEmail : t.kindleNotConfigured,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final saved = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) =>
                      _KindleFormPage(initial: c ?? KindleSender.empty),
                ),
              );
              if (saved == true) await _reload();
            },
          ),
        ),
      ],
    );
  }
}

class _KindleFormPage extends StatefulWidget {
  final KindleConfig initial;
  const _KindleFormPage({required this.initial});

  @override
  State<_KindleFormPage> createState() => _KindleFormPageState();
}

class _KindleFormPageState extends State<_KindleFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _user;
  late final TextEditingController _pass;
  late final TextEditingController _from;
  late final TextEditingController _to;
  late bool _ssl;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final c = widget.initial;
    _host = TextEditingController(text: c.host);
    _port = TextEditingController(text: c.port.toString());
    _user = TextEditingController(text: c.username);
    _pass = TextEditingController(text: c.password);
    _from = TextEditingController(text: c.fromAddress);
    _to = TextEditingController(text: c.kindleEmail);
    _ssl = c.ssl;
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  KindleConfig _read() {
    return KindleConfig(
      host: _host.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? 465,
      ssl: _ssl,
      username: _user.text.trim(),
      password: _pass.text,
      fromAddress: _from.text.trim(),
      kindleEmail: _to.text.trim(),
    );
  }

  Future<void> _save({bool pop = true}) async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await KindleSender.save(_read());
      if (!mounted) return;
      showAppSnack(context, AppLocalizations.of(context)!.kindleSaved);
      if (pop) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final cfg = _read();
      await KindleSender.save(cfg);
      await KindleSender.sendTest(config: cfg);
      if (!mounted) return;
      showAppSnack(context, AppLocalizations.of(context)!.kindleTestSent);
    } catch (error) {
      if (!mounted) return;
      final t = AppLocalizations.of(context)!;
      showAppSnack(context, '${t.kindleTestFailed}: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(t.kindleTitle)),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Text(
                t.kindleConfigHint,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _host,
                decoration: InputDecoration(
                  labelText: t.kindleSmtpHost,
                  hintText: 'smtp.gmail.com',
                ),
                autocorrect: false,
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? t.kindleNotConfigured
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _port,
                decoration: InputDecoration(labelText: t.kindleSmtpPort),
                keyboardType: TextInputType.number,
                validator: (v) {
                  final n = int.tryParse((v ?? '').trim());
                  if (n == null || n < 1 || n > 65535) {
                    return t.kindleNotConfigured;
                  }
                  return null;
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t.kindleUseSsl),
                value: _ssl,
                onChanged: (v) => setState(() => _ssl = v),
              ),
              const SizedBox(height: 4),
              TextFormField(
                controller: _user,
                decoration: InputDecoration(labelText: t.kindleSmtpUser),
                autocorrect: false,
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? t.kindleNotConfigured
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _pass,
                decoration: InputDecoration(labelText: t.kindleSmtpPassword),
                obscureText: true,
                autocorrect: false,
                validator: (v) =>
                    (v == null || v.isEmpty) ? t.kindleNotConfigured : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _from,
                decoration: InputDecoration(labelText: t.kindleFromAddress),
                autocorrect: false,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _to,
                decoration: InputDecoration(labelText: t.kindleKindleEmail),
                autocorrect: false,
                keyboardType: TextInputType.emailAddress,
                validator: (v) {
                  final s = (v ?? '').trim();
                  if (s.isEmpty || !s.contains('@')) {
                    return t.kindleNotConfigured;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _busy ? null : () => _save(),
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(t.save),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _busy ? null : _test,
                child: Text(t.kindleTestSend),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
