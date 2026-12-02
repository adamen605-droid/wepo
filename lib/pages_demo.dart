import 'package:flutter/material.dart';

const _ink = Color(0xFF14213D);
const _blue = Color(0xFF3156D3);
const _canvas = Color(0xFFF4F6FB);
const _muted = Color(0xFF6F7D95);

class LinkPadiDemoApp extends StatelessWidget {
  const LinkPadiDemoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LinkPadi Demo',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: _blue),
      scaffoldBackgroundColor: _canvas,
      fontFamily: 'Arial',
    ),
    home: const _DemoHome(),
  );
}

class _WithdrawalRequest {
  const _WithdrawalRequest({required this.name, required this.bank, required this.accountNumber, required this.createdAt});
  final String name;
  final String bank;
  final String accountNumber;
  final DateTime createdAt;
}

class _DemoHome extends StatefulWidget {
  const _DemoHome();
  @override
  State<_DemoHome> createState() => _DemoHomeState();
}

class _DemoHomeState extends State<_DemoHome> {
  int _tab = 0;
  int _profileTaps = 0;
  bool _registrationContinued = false;
  bool _demoRegistered = false;
  bool _requestSent = false;
  final _name = TextEditingController();
  final _account = TextEditingController();
  final _bank = TextEditingController();
  final List<_WithdrawalRequest> _requests = [];

  @override
  void dispose() {
    _name.dispose();
    _account.dispose();
    _bank.dispose();
    super.dispose();
  }

  void _onProfileTap() {
    _profileTaps++;
    if (_profileTaps >= 12) {
      _profileTaps = 0;
      setState(() => _tab = 3);
    } else if (_profileTaps == 1) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Tap the profile icon 12 times to open the demo admin view.'),
        duration: Duration(seconds: 2),
      ));
    }
  }

  void _submitWithdrawal() {
    if (!_demoRegistered) {
      setState(() => _tab = 0);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Complete the registration demo first.')));
      return;
    }
    if (_name.text.trim().isEmpty || _bank.text.trim().isEmpty || _account.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Fill the sample name, bank, and account fields.')));
      return;
    }
    setState(() {
      _requests.insert(0, _WithdrawalRequest(
        name: _name.text.trim(),
        bank: _bank.text.trim(),
        accountNumber: _account.text.trim(),
        createdAt: DateTime.now(),
      ));
      _requestSent = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Demo request added to this browser session only.')));
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = _tab == 3;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Row(children: [
          Icon(Icons.hub_rounded, color: _blue),
          SizedBox(width: 8),
          Text('LinkPadi', style: TextStyle(color: _ink, fontWeight: FontWeight.w800)),
        ]),
        actions: [IconButton(
          tooltip: 'Profile — tap 12 times for demo admin',
          onPressed: _onProfileTap,
          icon: const Icon(Icons.account_circle_outlined, color: _ink),
        )],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 24), children: [
              const _DemoBanner(),
              const SizedBox(height: 16),
              if (_tab == 0) _registrationPage(),
              if (_tab == 1) _withdrawalPage(),
              if (_tab == 2) _profilePage(),
              if (isAdmin) _adminPage(),
            ]),
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: isAdmin ? 2 : _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.person_add_alt_1), label: 'Register'),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'Withdraw'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
        ],
      ),
    );
  }

  Widget _registrationPage() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const _PageHeading(title: 'Create your account', subtitle: 'Registration preview'),
    const SizedBox(height: 12),
    _card(children: [
      const _StepLine(number: '1', title: 'Review the registration step'),
      const SizedBox(height: 14),
      const Text('A real recipient account is not configured in this public demo. No transfer can be made or verified here.', style: TextStyle(color: _muted, height: 1.45)),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: _canvas, borderRadius: BorderRadius.circular(12)),
        child: const Row(children: [
          Icon(Icons.account_balance_outlined, color: _blue),
          SizedBox(width: 10),
          Expanded(child: Text('Payment details: unavailable in demo', style: TextStyle(fontWeight: FontWeight.w700))),
        ]),
      ),
      const SizedBox(height: 18),
      if (!_registrationContinued)
        FilledButton(onPressed: () => setState(() => _registrationContinued = true), child: const Text('Continue demo'))
      else ...[
        const _StepLine(number: '2', title: 'Preview the next step'),
        const SizedBox(height: 8),
        const Text('This only advances the on-screen demo. It does not confirm a payment or create a real account.', style: TextStyle(color: _muted, height: 1.45)),
        const SizedBox(height: 14),
        FilledButton(onPressed: () => setState(() { _demoRegistered = true; _tab = 1; }), child: const Text('Finish registration demo')),
      ],
      if (_demoRegistered) ...[
        const SizedBox(height: 12),
        const _StatusPill(text: 'Demo registration complete — no payment verified'),
      ],
    ]),
    const SizedBox(height: 14),
    _card(children: const [
      _StepLine(number: '3', title: 'Withdrawal requests'),
      SizedBox(height: 8),
      Text('A sample request can be entered on this device and viewed in the demo admin screen.', style: TextStyle(color: _muted, height: 1.45)),
    ]),
  ]);

  Widget _withdrawalPage() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const _PageHeading(title: 'Withdrawal request', subtitle: 'Local demonstration only'),
    const SizedBox(height: 12),
    _card(children: [
      if (!_demoRegistered) const _StatusPill(text: 'Complete the registration demo first'),
      const SizedBox(height: 12),
      const Text('Use fictional sample details only. Anyone with access to this browser session can open the admin view and see them.', style: TextStyle(color: _muted, height: 1.45)),
      const SizedBox(height: 16),
      _input(_name, 'Sample name', Icons.person_outline),
      const SizedBox(height: 12),
      _input(_bank, 'Sample bank', Icons.account_balance_outlined),
      const SizedBox(height: 12),
      _input(_account, 'Sample account number', Icons.numbers, keyboard: TextInputType.number),
      const SizedBox(height: 16),
      FilledButton.icon(onPressed: _submitWithdrawal, icon: const Icon(Icons.send_outlined), label: const Text('Add demo withdrawal request')),
      if (_requestSent) ...[
        const SizedBox(height: 12),
        const _StatusPill(text: 'Added in this open browser only; not sent to an admin elsewhere'),
      ],
    ]),
  ]);

  Widget _profilePage() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const _PageHeading(title: 'Profile', subtitle: 'Local demo session'),
    const SizedBox(height: 12),
    _card(children: [
      const Icon(Icons.account_circle_outlined, size: 48, color: _blue),
      const SizedBox(height: 12),
      const Text('No profile is stored or authenticated in this Pages demo.', style: TextStyle(color: _muted)),
      const SizedBox(height: 14),
      TextButton.icon(onPressed: _onProfileTap, icon: const Icon(Icons.admin_panel_settings_outlined), label: const Text('Tap profile icon 12 times for demo admin')),
    ]),
  ]);

  Widget _adminPage() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const _PageHeading(title: 'Demo admin inbox', subtitle: 'Public shortcut — not an authenticated admin area'),
    const SizedBox(height: 12),
    _card(children: [
      const _StatusPill(text: 'Anyone can open this screen; requests exist only in this browser session'),
      const SizedBox(height: 14),
      if (_requests.isEmpty)
        const Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Center(child: Text('No demo requests in this session.', style: TextStyle(color: _muted))))
      else
        for (var i = 0; i < _requests.length; i++) ...[
          if (i > 0) const Divider(height: 24),
          _requestCard(_requests[i]),
        ],
    ]),
  ]);

  Widget _requestCard(_WithdrawalRequest request) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(request.name, style: const TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w800)),
    const SizedBox(height: 8),
    _detail('Bank', request.bank),
    _detail('Payout account', request.accountNumber),
    _detail('Received', MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(request.createdAt))),
    const SizedBox(height: 8),
    const _StatusPill(text: 'Demo request — no funds or payout action'),
  ]);

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(top: 5),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 112, child: Text(label, style: const TextStyle(color: _muted))),
      Expanded(child: SelectableText(value, style: const TextStyle(color: _ink, fontWeight: FontWeight.w600))),
    ]),
  );

  Widget _input(TextEditingController controller, String label, IconData icon, {TextInputType? keyboard}) => TextField(
    controller: controller,
    keyboardType: keyboard,
    decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon), border: const OutlineInputBorder()),
  );

  Widget _card({required List<Widget> children}) => Card(
    color: Colors.white,
    elevation: 0,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Color(0xFFE6EAF2))),
    child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)),
  );
}

class _DemoBanner extends StatelessWidget {
  const _DemoBanner();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: const Color(0xFFFFF3D7), borderRadius: BorderRadius.circular(14)),
    child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.info_outline, color: Color(0xFF9A6200)),
      SizedBox(width: 10),
      Expanded(child: Text('PUBLIC STATIC DEMO — no real payments, verified registration, or payouts. Use fictional sample details only.', style: TextStyle(color: Color(0xFF76500E), height: 1.4, fontWeight: FontWeight.w600))),
    ]),
  );
}

class _PageHeading extends StatelessWidget {
  const _PageHeading({required this.title, required this.subtitle});
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: const TextStyle(color: _ink, fontSize: 24, fontWeight: FontWeight.w800)),
    const SizedBox(height: 4),
    Text(subtitle, style: const TextStyle(color: _muted)),
  ]);
}

class _StepLine extends StatelessWidget {
  const _StepLine({required this.number, required this.title});
  final String number;
  final String title;
  @override
  Widget build(BuildContext context) => Row(children: [
    CircleAvatar(radius: 15, backgroundColor: const Color(0xFFE9EEFF), child: Text(number, style: const TextStyle(color: _blue, fontWeight: FontWeight.w800))),
    const SizedBox(width: 10),
    Expanded(child: Text(title, style: const TextStyle(color: _ink, fontWeight: FontWeight.w700))),
  ]);
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(color: const Color(0xFFEAF0FF), borderRadius: BorderRadius.circular(10)),
    child: Text(text, style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w700)),
  );
}
