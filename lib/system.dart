import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

const navy = Color(0xFF14213D);
const blue = Color(0xFF3156D3);
const muted = Color(0xFF72809A);
const green = Color(0xFF1AAA7A);
const amber = Color(0xFFFFA63E);
const canvas = Color(0xFFF5F7FB);
const banks = ['Zenith Bank', 'OPay', 'PalmPay', 'Access Bank', 'Union Bank'];

class LinkPadiApp extends StatelessWidget {
  const LinkPadiApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LinkPadi',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: canvas,
      colorScheme: ColorScheme.fromSeed(seedColor: blue),
      fontFamily: 'Times New Roman',
    ),
    home: const LinkPadiHome(),
  );
}

class LinkPadiHome extends StatefulWidget {
  const LinkPadiHome({super.key});
  @override
  State<LinkPadiHome> createState() => _LinkPadiHomeState();
}

class _LinkPadiHomeState extends State<LinkPadiHome> {
  final _apiClient = BrowserClient()..withCredentials = true;
  int page = 0, amount = 0;
  String? bank, withdrawalBank;
  bool submitted = false, approved = false;
  bool termsAccepted = false;
  bool adminSignedIn = false, recipientConfigured = false, adminBusy = false;
  bool receiptBusy = false, receiptsLoading = false;
  bool accountLoading = true,
      withdrawalBusy = false,
      withdrawalsLoading = false,
      userWithdrawalsLoading = false;
  bool referralSaving = false;
  String? referralCode;
  int referralCount = 0, balanceKobo = 0, referralEarningsKobo = 0;
  String recipientDisplayName = 'Safe Haven';
  String? recipientMasked;
  bool recipientLoading = false;
  Uint8List? receiptBytes;
  String? receiptMimeType;
  String? receiptId;
  String? receiptReviewStatus;
  List<Map<String, dynamic>> adminReceipts = [];
  List<Map<String, dynamic>> adminWithdrawals = [];
  List<Map<String, dynamic>> userWithdrawals = [];
  final Set<String> viewedAdminReceiptIds = {};
  Timer? withdrawalStatusTimer;
  Timer? receiptStatusTimer;
  Timer? accountStatusTimer;
  Timer? recipientStatusTimer;
  int profileIconTaps = 0;
  final adminPassword = TextEditingController();
  final recipientAccount = TextEditingController();
  final recipientNameInput = TextEditingController(text: 'Safe Haven');
  final recipientDisplayAccount = TextEditingController();
  final referralInput = TextEditingController();
  final withdrawalName = TextEditingController();
  final withdrawalAccount = TextEditingController();
  final withdrawalAmount = TextEditingController();
  final transactions = <TransactionItem>[];

  @override
  void initState() {
    super.initState();
    receiptId = web.window.sessionStorage.getItem('linkpadi_receipt_id');
    submitted = receiptId != null;
    if (submitted) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) {
          refreshReceiptStatus(showToast: false);
          startReceiptStatusPolling();
        },
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => loadRecipientAccount());
    recipientStatusTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) loadRecipientAccount(showErrors: false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => loadAccountProfile());
  }

  @override
  void dispose() {
    withdrawalStatusTimer?.cancel();
    receiptStatusTimer?.cancel();
    accountStatusTimer?.cancel();
    recipientStatusTimer?.cancel();
    adminPassword.dispose();
    recipientAccount.dispose();
    recipientNameInput.dispose();
    recipientDisplayAccount.dispose();
    referralInput.dispose();
    withdrawalName.dispose();
    withdrawalAccount.dispose();
    withdrawalAmount.dispose();
    _apiClient.close();
    super.dispose();
  }

  String money(int value) {
    final digits = value.toString();
    final grouped = digits.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (match) => ',',
    );
    return '₦$grouped';
  }

  String get depositStatusLabel {
    if (receiptReviewStatus == 'approved' || approved) return 'Success';
    if (receiptReviewStatus == 'rejected') return 'Rejected';
    if (receiptReviewStatus == 'pending' || submitted) return 'Pending';
    return '₦0.00';
  }

  Color get depositStatusColor {
    if (receiptReviewStatus == 'approved' || approved) return green;
    if (receiptReviewStatus == 'rejected') return Colors.red;
    if (receiptReviewStatus == 'pending' || submitted) return amber;
    return muted;
  }

  void toast(String message, {bool success = true}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: success ? navy : Colors.red.shade700,
        content: Text(message),
      ),
    );
  }

  Future<void> copy(String value, String confirmation) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) toast(confirmation);
  }

  void register() {
    if (!termsAccepted) {
      toast(
        'Please accept the Terms & Conditions before continuing.',
        success: false,
      );
      return;
    }
    if (bank == null) {
      toast('Please select your preferred bank.', success: false);
      return;
    }
    const options = [1010, 1000, 991, 1002];
    setState(() => amount = options[Random().nextInt(options.length)]);
    toast(
      'Amount generated. Copy the recipient account, complete your transfer, then upload the receipt.',
    );
  }

  void termsButtonPressed() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Terms & Conditions'),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Using LinkPadi',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 8),
              Text(
                'Only submit accurate registration, payment, referral and bank details. Do not use another person’s information without permission.',
              ),
              SizedBox(height: 10),
              Text(
        'Deposits and withdrawal requests remain pending until reviewed. An approved withdrawal is not marked paid until the administrator confirms payment.',
              ),
              SizedBox(height: 10),
              Text(
                'Keep your login and payment details private. Do not share passwords, PINs or one-time codes. False receipts, abuse, or attempts to manipulate referrals may result in account suspension.',
              ),
              SizedBox(height: 10),
              Text(
                'By continuing, you confirm that you understand these rules and will only submit accurate payment details.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void profileIconTapped() {
    profileIconTaps++;
    if (profileIconTaps >= 12) {
      profileIconTaps = 0;
      selectPage(3);
    }
  }

  void selectPage(int value) {
    if (!mounted) return;
    setState(() => page = value);
    if (value == 2) {
      loadUserWithdrawals();
      withdrawalStatusTimer?.cancel();
      withdrawalStatusTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) {
          if (mounted && page == 2) loadUserWithdrawals(showErrors: false);
        },
      );
    } else {
      withdrawalStatusTimer?.cancel();
      withdrawalStatusTimer = null;
    }
  }

  Future<http.Response> apiRequest(
    String path, {
    String method = 'GET',
    Object? body,
  }) async {
    final request = http.Request(method, Uri.base.resolve(path));
    request.headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final streamed = await _apiClient.send(request);
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message =
          'The secure service returned an error (${response.statusCode}).';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw ApiRequestException(message);
    }
    return response;
  }

  Future<void> loadAccountProfile() async {
    try {
      final response = await apiRequest('/api/account');
      final data = jsonDecode(response.body) as Map;
      if (!mounted) return;
      setState(() {
        referralCode = data['referralCode'] as String?;
        referralCount = data['successfulReferralCount'] as int? ?? 0;
        balanceKobo = data['balanceKobo'] as int? ?? 0;
        referralEarningsKobo = data['referralEarningsKobo'] as int? ?? 0;
        accountLoading = false;
      });
      await loadUserWithdrawals(showErrors: false);
      accountStatusTimer ??= Timer.periodic(
        const Duration(seconds: 15),
        (_) {
          if (mounted) loadAccountProfile();
        },
      );
    } catch (error) {
      if (mounted) setState(() => accountLoading = false);
      if (mounted) toast(apiError(error), success: false);
    }
  }

  Future<void> applyReferralCode() async {
    final code = referralInput.text.trim().toUpperCase();
    if (code.isEmpty) {
      toast('Enter the referral code you received.', success: false);
      return;
    }
    setState(() => referralSaving = true);
    try {
      await apiRequest(
        '/api/account/referral',
        method: 'POST',
        body: {'referralCode': code},
      );
      referralInput.clear();
      if (mounted) toast('Referral code saved to your account.');
      await loadAccountProfile();
    } catch (error) {
      if (mounted) toast(apiError(error), success: false);
    } finally {
      if (mounted) setState(() => referralSaving = false);
    }
  }

  Future<void> loadUserWithdrawals({bool showErrors = true}) async {
    if (!mounted || userWithdrawalsLoading) return;
    setState(() => userWithdrawalsLoading = true);
    try {
      final response = await apiRequest('/api/withdrawals');
      final data = jsonDecode(response.body) as Map;
      final items = (data['withdrawals'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      if (mounted) setState(() => userWithdrawals = items);
    } catch (error) {
      if (mounted && showErrors) {
        toast(
          apiError(error, fallback: 'Could not refresh withdrawal status.'),
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => userWithdrawalsLoading = false);
    }
  }

  Future<void> submitWithdrawal() async {
    final bankValue = withdrawalBank;
    final amountValue = int.tryParse(withdrawalAmount.text.trim());
    if (bankValue == null || amountValue == null || amountValue < 1) {
      toast('Choose a bank and enter a valid amount.', success: false);
      return;
    }
    setState(() => withdrawalBusy = true);
    try {
      await apiRequest(
        '/api/withdrawals',
        method: 'POST',
        body: {
          'termsAccepted': true,
          'accountName': withdrawalName.text.trim(),
          'bank': bankValue,
          'accountNumber': withdrawalAccount.text.trim(),
          'amount': amountValue,
        },
      );
      withdrawalName.clear();
      withdrawalAccount.clear();
      withdrawalAmount.clear();
      await loadUserWithdrawals(showErrors: false);
      if (mounted) {
        toast('Withdrawal request sent. Status: PENDING.');
      }
    } catch (error) {
      if (mounted) {
        toast(
          apiError(error, fallback: 'Withdrawal request could not be sent.'),
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => withdrawalBusy = false);
    }
  }

  String apiError(
    dynamic error, {
    String fallback = 'The secure service could not be reached.',
  }) {
    return error is ApiRequestException ? error.message : fallback;
  }

  Future<void> loadRecipientAccount({bool copyAfterLoad = false, bool showErrors = true}) async {
    if (recipientLoading) return;
    setState(() => recipientLoading = true);
    try {
      final response = await apiRequest('/api/recipient');
      final data = jsonDecode(response.body) as Map;
      final value = data['accountNumber'] as String?;
      final accountName = data['accountName'] as String? ?? 'Safe Haven';
      if (value == null || value.isEmpty) {
        throw StateError('Recipient account is not configured.');
      }
      if (!mounted) return;
      setState(() {
        recipientDisplayAccount.text = value;
        recipientDisplayName = accountName;
      });
      if (copyAfterLoad) {
        await copy(value, 'Recipient account number copied.');
      }
    } catch (error) {
      if (showErrors) {
        toast(
          apiError(
            error,
            fallback:
                'Recipient account is not configured or the secure service is unavailable.',
          ),
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => recipientLoading = false);
    }
  }

  Future<void> copyRecipientAccount() =>
      loadRecipientAccount(copyAfterLoad: true);

  Future<void> adminLogin() async {
    if (adminPassword.text.isEmpty) {
      toast('Enter the administrator password.', success: false);
      return;
    }
    setState(() => adminBusy = true);
    try {
      await apiRequest(
        '/api/admin/session',
        method: 'POST',
        body: {'password': adminPassword.text},
      );
      adminPassword.clear();
      if (!mounted) return;
      setState(() => adminSignedIn = true);
      await loadRecipientSettings();
      await loadAdminReceipts();
      await loadAdminWithdrawals();
    } catch (error) {
      toast(
        apiError(
          error,
          fallback:
              'Admin sign-in failed. Check the password and secure service.',
        ),
        success: false,
      );
    } finally {
      if (mounted) setState(() => adminBusy = false);
    }
  }

  Future<void> loadRecipientSettings() async {
    try {
      final response = await apiRequest('/api/admin/recipient');
      final data = jsonDecode(response.body) as Map;
      if (mounted) {
        setState(() {
          recipientConfigured = data['configured'] == true;
          recipientMasked = data['masked'] as String?;
          recipientNameInput.text = data['accountName'] as String? ?? 'Safe Haven';
        });
      }
    } catch (error) {
      toast(apiError(error), success: false);
    }
  }

  Future<void> saveRecipient() async {
    setState(() => adminBusy = true);
    try {
      final response = await apiRequest(
        '/api/admin/recipient',
        method: 'PUT',
        body: {
          'accountNumber': recipientAccount.text,
          'accountName': recipientNameInput.text,
        },
      );
      final data = jsonDecode(response.body) as Map;
      recipientAccount.clear();
      if (mounted) {
        setState(() {
          recipientConfigured = true;
          recipientMasked = data['masked'] as String?;
          recipientDisplayName = data['accountName'] as String? ?? recipientNameInput.text.trim();
        });
      }
      if (mounted) toast('Registration-fee recipient account saved securely.');
    } catch (error) {
      toast(
        apiError(error, fallback: 'Could not save the recipient account.'),
        success: false,
      );
    } finally {
      if (mounted) setState(() => adminBusy = false);
    }
  }

  Future<void> removeRecipient() async {
    setState(() => adminBusy = true);
    try {
      await apiRequest('/api/admin/recipient', method: 'DELETE');
      if (mounted) {
        setState(() {
          recipientConfigured = false;
          recipientMasked = null;
          recipientDisplayName = 'Safe Haven';
          recipientNameInput.text = 'Safe Haven';
        });
      }
      if (mounted) toast('Recipient account removed.');
    } catch (error) {
      toast(
        apiError(error, fallback: 'Could not remove the recipient account.'),
        success: false,
      );
    } finally {
      if (mounted) setState(() => adminBusy = false);
    }
  }

  Future<void> adminLogout() async {
    try {
      await apiRequest('/api/admin/session', method: 'DELETE');
    } catch (_) {}
    if (mounted) {
      setState(() {
        adminSignedIn = false;
        recipientConfigured = false;
        recipientMasked = null;
      });
    }
  }

  Future<void> chooseReceipt() async {
    if (amount <= 0) {
      toast(
        'Generate your registration amount before uploading a receipt.',
        success: false,
      );
      return;
    }
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png'],
        withData: true,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        toast('Choose a JPG or PNG receipt smaller than 5 MB.', success: false);
        return;
      }
      final extension = file.extension?.toLowerCase();
      final mime = extension == 'png' ? 'image/png' : 'image/jpeg';
      setState(() {
        receiptBytes = bytes;
        receiptMimeType = mime;
      });
      toast('Receipt image selected. Tap upload to send it securely.');
    } catch (_) {
      toast('Could not open the image picker on this device.', success: false);
    }
  }

  Future<void> uploadReceipt() async {
    if (!termsAccepted) {
      toast(
        'Accept the Terms & Conditions before uploading a receipt.',
        success: false,
      );
      return;
    }
    final bytes = receiptBytes;
    final mime = receiptMimeType;
    if (amount <= 0 || bytes == null || mime == null) {
      toast(
        'Generate an amount and select a receipt image first.',
        success: false,
      );
      return;
    }
    setState(() => receiptBusy = true);
    try {
      final response = await apiRequest(
        '/api/receipts',
        method: 'POST',
        body: {
          'termsAccepted': true,
          'amount': amount,
          'mimeType': mime,
          'fileData': base64Encode(bytes),
        },
      );
      if (!mounted) return;
      final result = jsonDecode(response.body) as Map;
      setState(() {
        submitted = true;
        approved = false;
        receiptId = result['id'] as String?;
        receiptReviewStatus = 'pending';
        receiptBytes = null;
        receiptMimeType = null;
        transactions.insert(
          0,
          TransactionItem(
            'Registration receipt',
            'Pending admin review',
            amount,
            Icons.receipt_long_outlined,
            amber,
          ),
        );
      });
      if (receiptId != null) {
        web.window.sessionStorage.setItem('linkpadi_receipt_id', receiptId!);
        startReceiptStatusPolling();
      }
      toast('Receipt submitted securely for administrator review.');
    } catch (error) {
      toast(
        apiError(error, fallback: 'Receipt upload failed. Please try again.'),
        success: false,
      );
    } finally {
      if (mounted) setState(() => receiptBusy = false);
    }
  }

  void startReceiptStatusPolling() {
    receiptStatusTimer?.cancel();
    if (receiptId == null) return;
    receiptStatusTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => refreshReceiptStatus(showToast: false),
    );
  }

  Future<void> refreshReceiptStatus({bool showToast = true}) async {
    final id = receiptId;
    if (id == null) return;
    try {
      final response = await apiRequest('/api/receipts/$id/status');
      final data = jsonDecode(response.body) as Map;
      final status = data['status'] as String?;
      if (mounted && status != null) {
        setState(() {
          receiptReviewStatus = status;
          approved = status == 'approved';
        });
        if (showToast) {
          final label = status == 'approved'
              ? 'SUCCESS'
              : status.toUpperCase();
          toast('Deposit status: $label.');
        }
        if (status == 'approved') await loadAccountProfile();
      }
    } catch (error) {
      if (showToast) {
        toast(
          apiError(error, fallback: 'Could not refresh receipt status.'),
          success: false,
        );
      }
    }
  }

  Future<void> viewAndMarkAdminReceipt(String id, String mimeType) async {
    await viewAdminReceipt(id, mimeType);
    if (mounted) setState(() => viewedAdminReceiptIds.add(id));
  }

  Future<void> deleteAdminReceipt(String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete receipt?'),
        content: const Text('This permanently deletes the receipt image and removes it from the user’s receipt status. Make sure you have finished reviewing it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete permanently')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await apiRequest('/api/admin/receipts/$id', method: 'DELETE');
      if (!mounted) return;
      setState(() {
        adminReceipts.removeWhere((receipt) => receipt['id'] == id);
        viewedAdminReceiptIds.remove(id);
      });
      toast('Receipt deleted for both admin and user.');
    } catch (error) {
      if (mounted) toast(apiError(error, fallback: 'Could not delete the receipt.'), success: false);
    }
  }

  Future<void> loadAdminReceipts() async {
    setState(() => receiptsLoading = true);
    try {
      final response = await apiRequest('/api/admin/receipts');
      final data = jsonDecode(response.body) as Map;
      final items = (data['receipts'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      if (mounted) setState(() => adminReceipts = items);
    } catch (error) {
      toast(apiError(error), success: false);
    } finally {
      if (mounted) setState(() => receiptsLoading = false);
    }
  }

  Future<void> loadAdminWithdrawals() async {
    setState(() => withdrawalsLoading = true);
    try {
      final response = await apiRequest('/api/admin/withdrawals');
      final data = jsonDecode(response.body) as Map;
      final items = (data['withdrawals'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      if (mounted) setState(() => adminWithdrawals = items);
    } catch (error) {
      if (mounted) toast(apiError(error), success: false);
    } finally {
      if (mounted) setState(() => withdrawalsLoading = false);
    }
  }

  Future<void> setWithdrawalStatus(String id, String status) async {
    try {
      await apiRequest(
        '/api/admin/withdrawals/$id/status',
        method: 'POST',
        body: {'status': status},
      );
      await loadAdminWithdrawals();
      if (mounted) toast('Withdrawal marked $status.');
    } catch (error) {
      if (mounted) toast(apiError(error), success: false);
    }
  }

  Future<void> setReceiptStatus(String id, String status) async {
    try {
      await apiRequest(
        '/api/admin/receipts/$id/status',
        method: 'POST',
        body: {'status': status},
      );
      await loadAdminReceipts();
      if (mounted) toast('Receipt marked $status.');
    } catch (error) {
      toast(
        apiError(error, fallback: 'Could not update receipt status.'),
        success: false,
      );
    }
  }

  Future<void> viewAdminReceipt(String id, String mimeType) async {
    try {
      final response = await apiRequest('/api/admin/receipts/$id/file');
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680, maxHeight: 760),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Private receipt',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: navy,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: Image.memory(
                      response.bodyBytes,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Text(
                        'This receipt image could not be displayed.',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    mimeType,
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      toast(
        apiError(error, fallback: 'Receipt could not be loaded.'),
        success: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final pages = [
      registrationPage(),
      dashboardPage(),
      withdrawalPage(),
      adminGatePage(),
    ];
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            if (wide)
              SideNav(
                page: page,
                select: selectPage,
              ),
            Expanded(
              child: Column(
                children: [
                  TopBar(onProfileTap: profileIconTapped),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: pages[page],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: page > 2 ? 0 : page,
              onDestinationSelected: selectPage,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.person_add_alt_1_outlined),
                  label: 'Join',
                ),
                NavigationDestination(
                  icon: Icon(Icons.grid_view_outlined),
                  label: 'Dashboard',
                ),
                NavigationDestination(
                  icon: Icon(Icons.account_balance_wallet_outlined),
                  label: 'Withdraw',
                ),
              ],
            ),
    );
  }

  Widget registrationPage() => SingleChildScrollView(
    key: const ValueKey('registration'),
    padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 18),
            Text(
              'Start earning with your network.',
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontSize: MediaQuery.sizeOf(context).width < 380 ? 28 : 34,
                fontWeight: FontWeight.w800,
                color: navy,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Register, activate your account, and view your receipt status.',
              style: TextStyle(color: muted, fontSize: 16),
            ),
            const SizedBox(height: 26),
            LayoutBuilder(
              builder: (context, box) => box.maxWidth > 720
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 6, child: registrationCard()),
                        const SizedBox(width: 20),
                        const Expanded(flex: 4, child: HowItWorks()),
                      ],
                    )
                  : Column(
                      children: [
                        registrationCard(),
                        const SizedBox(height: 18),
                        const HowItWorks(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget registrationCard() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading(
          icon: Icons.rocket_launch_outlined,
          title: 'Activate your account',
          subtitle: 'Make your one-time registration deposit to get started.',
        ),
        const SizedBox(height: 24),
        const Text(
          'Referral code (optional)',
          style: TextStyle(fontWeight: FontWeight.w700, color: navy),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: referralInput,
                textCapitalization: TextCapitalization.characters,
                maxLength: 10,
                decoration: fieldDecoration(
                  'Enter your referrer’s code',
                ).copyWith(counterText: ''),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: referralSaving ? null : applyReferralCode,
              child: Text(referralSaving ? 'Saving…' : 'Apply'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Select payment bank',
          style: TextStyle(fontWeight: FontWeight.w700, color: navy),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: bank,
          decoration: fieldDecoration('Choose your preferred bank'),
          items: banks
              .map(
                (value) => DropdownMenuItem(value: value, child: Text(value)),
              )
              .toList(),
          onChanged: (value) => setState(() => bank = value),
        ),
        const SizedBox(height: 20),
        const Text(
          'Recipient account',
          style: TextStyle(fontWeight: FontWeight.w700, color: navy),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
          decoration: BoxDecoration(
            color: const Color(0xFFF5F7FB),
            border: Border.all(color: const Color(0xFFDCE2EF)),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Text(
            recipientDisplayName,
            style: const TextStyle(color: navy, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Recipient account number',
          style: TextStyle(fontWeight: FontWeight.w700, color: navy),
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: recipientDisplayAccount,
          readOnly: true,
          decoration:
              fieldDecoration(
                recipientLoading
                    ? 'Loading account number…'
                    : 'Recipient account number',
              ).copyWith(
                suffixIcon: IconButton(
                  tooltip: 'Copy account number',
                  icon: const Icon(Icons.copy_rounded, color: blue),
                  onPressed: recipientLoading ? null : copyRecipientAccount,
                ),
              ),
        ),
        const SizedBox(height: 22),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: termsAccepted,
              onChanged: (value) {
                final accepted = value ?? false;
                setState(() {
                  termsAccepted = accepted;
                });
              },
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('I agree to the '),
                    TextButton(
                      onPressed: termsButtonPressed,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('Terms & Conditions'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: register,
          icon: const Icon(Icons.arrow_forward_rounded),
          label: const Text('Register & generate amount'),
          style: primaryButton,
        ),
        if (amount > 0) ...[
          const SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF0FF),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'YOUR REGISTRATION AMOUNT',
                  style: TextStyle(
                    color: blue,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .6,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  money(amount),
                  style: const TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    color: navy,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Transfer only to the recipient shown above. Upload a JPG or PNG receipt after payment.',
                  style: TextStyle(color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: receiptBusy ? null : chooseReceipt,
            icon: const Icon(Icons.image_outlined),
            label: Text(
              receiptBytes == null
                  ? 'Choose receipt image'
                  : 'Receipt image selected',
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 49),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: receiptBusy ? null : uploadReceipt,
            icon: receiptBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.cloud_upload_outlined),
            label: Text(
              receiptBusy ? 'Uploading securely…' : 'Submit receipt for review',
            ),
            style: primaryButton,
          ),
          if (submitted)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  StatusChip(
                    label:
                        (receiptReviewStatus == 'approved'
                                ? 'SUCCESS'
                                : receiptReviewStatus ??
                                      (approved ? 'approved' : 'pending'))
                            .toUpperCase(),
                    color: depositStatusColor,
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    onPressed: refreshReceiptStatus,
                    child: const Text('Check status'),
                  ),
                ],
              ),
            ),
        ],
      ],
    ),
  );

  Widget dashboardPage() => SingleChildScrollView(
    key: const ValueKey('dashboard'),
    padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your referral dashboard',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: navy,
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'Here is how your referral account is doing today.',
              style: TextStyle(color: muted),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                MetricCard(
                  title: 'Available balance',
                  value: accountLoading ? '…' : money(balanceKobo ~/ 100),
                  icon: Icons.account_balance_wallet_outlined,
                  color: blue,
                ),
                MetricCard(
                  title: 'Referral earnings',
                  value: accountLoading ? '…' : money(referralEarningsKobo ~/ 100),
                  icon: Icons.card_giftcard_outlined,
                  color: green,
                ),
                MetricCard(
                  title: 'Successful referrals',
                  value: accountLoading ? '…' : '$referralCount',
                  icon: Icons.group_outlined,
                  color: amber,
                ),
                MetricCard(
                  title: 'Deposit status',
                  value: depositStatusLabel,
                  icon: Icons.verified_user_outlined,
                  color: depositStatusColor,
                ),
              ],
            ),
            const SizedBox(height: 20),
            LayoutBuilder(
              builder: (context, box) => box.maxWidth > 800
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 6, child: referralCard()),
                        const SizedBox(width: 18),
                        Expanded(flex: 5, child: activityCard()),
                      ],
                    )
                  : Column(
                      children: [
                        referralCard(),
                        const SizedBox(height: 18),
                        activityCard(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget referralCard() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading(
          icon: Icons.share_outlined,
          title: 'Referral sharing',
          subtitle: 'Share the website and let people enter your code.',
        ),
        const SizedBox(height: 18),
        const Text(
          'Your permanent referral code',
          style: TextStyle(fontWeight: FontWeight.w700, color: navy),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                accountLoading ? 'Loading…' : (referralCode ?? 'Unavailable'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.3,
                  color: blue,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Copy referral code',
              onPressed: referralCode == null
                  ? null
                  : () => copy(referralCode!, 'Referral code copied.'),
              icon: const Icon(Icons.copy_rounded, color: blue),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Website link',
          style: TextStyle(fontWeight: FontWeight.w700, color: navy),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                Uri.base.origin,
                style: const TextStyle(color: muted),
              ),
            ),
            IconButton(
              tooltip: 'Copy website link',
              onPressed: () => copy(Uri.base.origin, 'Website link copied.'),
              icon: const Icon(Icons.copy_rounded, color: blue),
            ),
          ],
        ),
        const SizedBox(height: 5),
        const Text(
          'Share this website link and your code. When an invitee submits a deposit receipt and an administrator approves it, ₦500 is credited to your balance once.',
          style: TextStyle(color: muted, height: 1.45),
        ),
      ],
    ),
  );

  Widget activityCard() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Recent activity',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: navy,
          ),
        ),
        const SizedBox(height: 12),
        if (transactions.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'Your transactions will appear here.',
                style: TextStyle(color: muted),
              ),
            ),
          )
        else
          ...transactions
              .take(5)
              .map(
                (item) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: item.color.withValues(alpha: .13),
                    child: Icon(item.icon, color: item.color, size: 19),
                  ),
                  title: Text(
                    item.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Text(item.subtitle),
                  trailing: Text(
                    money(item.value),
                    style: const TextStyle(
                      color: navy,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
      ],
    ),
  );

  Widget withdrawalPage() => SingleChildScrollView(
    key: const ValueKey('withdrawal'),
    padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Withdrawals',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: navy,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Submit your request and payout details for administrator review. Requests are not automatic payments; the administrator verifies eligibility and processes them.',
              style: TextStyle(color: muted, height: 1.45),
            ),
            const SizedBox(height: 20),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: withdrawalName,
                    textCapitalization: TextCapitalization.words,
                    decoration: fieldDecoration('Account holder name'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: withdrawalBank,
                    decoration: fieldDecoration('Choose withdrawal bank'),
                    items: banks
                        .map(
                          (value) => DropdownMenuItem(
                            value: value,
                            child: Text(value),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setState(() => withdrawalBank = value),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: withdrawalAccount,
                    keyboardType: TextInputType.number,
                    decoration: fieldDecoration('Withdrawal account number'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: withdrawalAmount,
                    keyboardType: TextInputType.number,
                    decoration: fieldDecoration('Amount (₦)'),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: withdrawalBusy ? null : submitWithdrawal,
                    icon: const Icon(Icons.send_outlined),
                    label: Text(
                      withdrawalBusy
                          ? 'Submitting…'
                          : 'Submit withdrawal request',
                    ),
                    style: primaryButton,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Details are encrypted at rest and shown only in the signed-in admin inbox. Double-check the account number before submitting.',
                    style: TextStyle(color: muted, height: 1.4, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Your withdrawal requests',
                          style: TextStyle(fontWeight: FontWeight.w800, color: navy),
                        ),
                      ),
                      IconButton(
                        onPressed: userWithdrawalsLoading ? null : loadUserWithdrawals,
                        tooltip: 'Refresh withdrawal status',
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  if (userWithdrawalsLoading) const LinearProgressIndicator(),
                  if (!userWithdrawalsLoading && userWithdrawals.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Text('No withdrawal requests yet.', style: TextStyle(color: muted)),
                    ),
                  ...userWithdrawals.map((request) {
                    final status = request['status'] as String? ?? 'pending';
                    final color = status == 'paid' || status == 'approved'
                        ? green
                        : status == 'rejected'
                            ? Colors.red
                            : amber;
                    final label = status == 'approved' || status == 'paid'
                        ? 'SUCCESS'
                        : status.toUpperCase();
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.account_balance_wallet_outlined, color: blue),
                      title: Text(money(request['amount'] as int? ?? 0)),
                      subtitle: Text(
                        status == 'approved'
                            ? 'Approved by admin; payment may still be processing.'
                            : 'Submitted ${request['createdAt'] ?? ''}',
                      ),
                      trailing: StatusChip(label: label, color: color),
                    );
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget adminGatePage() {
    final Widget content = adminSignedIn
        ? adminSettingsContent()
        : adminLoginContent();
    return Center(
      key: const ValueKey('admin-gate'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Panel(child: content),
        ),
      ),
    );
  }

  Widget adminSettingsContent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.admin_panel_settings_outlined, color: blue, size: 34),
      const SizedBox(height: 12),
      const Text(
        'Registration-fee recipient',
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 23,
          color: navy,
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Set the account users will pay to register. The account number is encrypted on the server and is not included in the public app files.',
        style: TextStyle(color: muted, height: 1.45),
      ),
      const SizedBox(height: 18),
      Text(
        recipientConfigured
            ? 'Current account: ${recipientMasked ?? 'configured'}'
            : 'No recipient account configured',
        style: const TextStyle(color: navy, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: recipientNameInput,
        maxLength: 80,
        textCapitalization: TextCapitalization.words,
        decoration: fieldDecoration('Recipient account name'),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: recipientAccount,
        keyboardType: TextInputType.number,
        maxLength: 10,
        decoration: fieldDecoration('New 10-digit account number (optional to keep current)'),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: adminBusy ? null : saveRecipient,
        icon: const Icon(Icons.save_outlined),
        label: const Text('Save recipient details'),
        style: primaryButton,
      ),
      if (recipientConfigured) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: adminBusy ? null : removeRecipient,
          icon: const Icon(Icons.delete_outline),
          label: const Text('Remove recipient account'),
        ),
      ],
      const SizedBox(height: 24),
      const Divider(),
      const SizedBox(height: 12),
      Row(
        children: [
          const Expanded(
            child: Text(
              'Receipt inbox',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: navy,
              ),
            ),
          ),
          IconButton(
            onPressed: receiptsLoading ? null : loadAdminReceipts,
            tooltip: 'Refresh receipts',
            icon: const Icon(Icons.refresh_rounded, color: blue),
          ),
        ],
      ),
      if (receiptsLoading) const LinearProgressIndicator(),
      if (!receiptsLoading && adminReceipts.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text(
            'No receipts have been submitted yet.',
            style: TextStyle(color: muted),
          ),
        )
      else
        ...adminReceipts.map(adminReceiptCard),
      const SizedBox(height: 24),
      const Divider(),
      const SizedBox(height: 12),
      Row(
        children: [
          const Expanded(
            child: Text(
              'Withdrawal inbox',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: navy,
              ),
            ),
          ),
          IconButton(
            onPressed: withdrawalsLoading ? null : loadAdminWithdrawals,
            tooltip: 'Refresh withdrawal requests',
            icon: const Icon(Icons.refresh_rounded, color: blue),
          ),
        ],
      ),
      if (withdrawalsLoading) const LinearProgressIndicator(),
      if (!withdrawalsLoading && adminWithdrawals.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text(
            'No withdrawal requests have been submitted.',
            style: TextStyle(color: muted),
          ),
        )
      else
        ...adminWithdrawals.map(adminWithdrawalCard),
      const SizedBox(height: 10),
      TextButton.icon(
        onPressed: adminBusy ? null : adminLogout,
        icon: const Icon(Icons.logout),
        label: const Text('Sign out'),
      ),
    ],
  );

  Widget adminReceiptCard(Map<String, dynamic> receipt) {
    final id = receipt['id'] as String? ?? '';
    final status = receipt['status'] as String? ?? 'pending';
    final mime = receipt['mimeType'] as String? ?? 'image/jpeg';
    final date = receipt['createdAt'] as String? ?? '';
    final receiptAmount = receipt['amount'] as int? ?? 0;
    final color = status == 'approved'
        ? green
        : status == 'rejected'
        ? Colors.red
        : amber;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F9FC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE3E8F1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Registration receipt • ${money(receiptAmount)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: navy,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      date,
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              StatusChip(label: status.toUpperCase(), color: color),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Reference: ${id.length > 10 ? id.substring(0, 10) : id}',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: id.isEmpty ? null : () => viewAndMarkAdminReceipt(id, mime),
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('View receipt'),
              ),
              if (viewedAdminReceiptIds.contains(id))
                TextButton.icon(
                  onPressed: id.isEmpty ? null : () => deleteAdminReceipt(id),
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  label: const Text('Delete receipt'),
                ),
              if (status == 'pending') ...[
                FilledButton.tonalIcon(
                  onPressed: id.isEmpty
                      ? null
                      : () => setReceiptStatus(id, 'approved'),
                  icon: const Icon(Icons.check),
                  label: const Text('Approve'),
                ),
                OutlinedButton.icon(
                  onPressed: id.isEmpty
                      ? null
                      : () => setReceiptStatus(id, 'rejected'),
                  icon: const Icon(Icons.close),
                  label: const Text('Reject'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget adminWithdrawalCard(Map<String, dynamic> request) {
    final id = request['id'] as String? ?? '';
    final status = request['status'] as String? ?? 'pending';
    final color = status == 'paid' || status == 'approved'
        ? green
        : status == 'rejected'
        ? Colors.red
        : amber;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F9FC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE3E8F1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Withdrawal • ${money(request['amount'] as int? ?? 0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: navy,
                  ),
                ),
              ),
              StatusChip(label: status.toUpperCase(), color: color),
            ],
          ),
          const SizedBox(height: 8),
          Text('Name: ${request['accountName'] ?? '—'}'),
          Text('Bank: ${request['bank'] ?? '—'}'),
          SelectableText('Account: ${request['accountNumber'] ?? '—'}'),
          Text('User referral code: ${request['accountCode'] ?? '—'}'),
          Text(
            'Submitted: ${request['createdAt'] ?? ''}',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          if (status == 'pending')
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: id.isEmpty
                      ? null
                      : () => setWithdrawalStatus(id, 'approved'),
                  child: const Text('Approve'),
                ),
                OutlinedButton(
                  onPressed: id.isEmpty
                      ? null
                      : () => setWithdrawalStatus(id, 'rejected'),
                  child: const Text('Reject'),
                ),
              ],
            )
          else if (status == 'approved')
            OutlinedButton(
              onPressed: id.isEmpty
                  ? null
                  : () => setWithdrawalStatus(id, 'paid'),
              child: const Text('Mark paid'),
            ),
        ],
      ),
    );
  }

  Widget adminLoginContent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.lock_outline_rounded, color: blue, size: 34),
      const SizedBox(height: 12),
      const Text(
        'Admin sign-in',
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 23,
          color: navy,
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Sign in with the server-configured administrator password to add or remove the registration-fee recipient account.',
        style: TextStyle(color: muted, height: 1.45),
      ),
      const SizedBox(height: 18),
      TextField(
        controller: adminPassword,
        obscureText: true,
        onSubmitted: (_) => adminLogin(),
        decoration: fieldDecoration('Administrator password'),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: adminBusy ? null : adminLogin,
        icon: const Icon(Icons.lock_open_outlined),
        label: Text(adminBusy ? 'Signing in…' : 'Sign in'),
        style: primaryButton,
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: () => setState(() => page = 0),
        icon: const Icon(Icons.arrow_back),
        label: const Text('Back to registration'),
      ),
    ],
  );
}

class ApiRequestException implements Exception {
  final String message;
  const ApiRequestException(this.message);
}

class TransactionItem {
  final String title, subtitle;
  final int value;
  final IconData icon;
  final Color color;
  const TransactionItem(
    this.title,
    this.subtitle,
    this.value,
    this.icon,
    this.color,
  );
}

class SideNav extends StatelessWidget {
  final int page;
  final ValueChanged<int> select;
  const SideNav({super.key, required this.page, required this.select});
  @override
  Widget build(BuildContext context) => Container(
    width: 230,
    color: navy,
    padding: const EdgeInsets.fromLTRB(15, 27, 15, 17),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 9),
          child: Brand(light: true),
        ),
        const SizedBox(height: 45),
        NavItem(
          icon: Icons.person_add_alt_1_outlined,
          title: 'Join now',
          selected: page == 0,
          onTap: () => select(0),
        ),
        NavItem(
          icon: Icons.grid_view_outlined,
          title: 'Dashboard',
          selected: page == 1,
          onTap: () => select(1),
        ),
        NavItem(
          icon: Icons.account_balance_wallet_outlined,
          title: 'Withdraw',
          selected: page == 2,
          onTap: () => select(2),
        ),
        const Spacer(),
      ],
    ),
  );
}

class TopBar extends StatelessWidget {
  final VoidCallback onProfileTap;
  const TopBar({super.key, required this.onProfileTap});
  @override
  Widget build(BuildContext context) => Container(
    height: MediaQuery.sizeOf(context).width < 600 ? 60 : 70,
    padding: EdgeInsets.symmetric(
      horizontal: MediaQuery.sizeOf(context).width < 600 ? 14 : 23,
    ),
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(bottom: BorderSide(color: Color(0xFFE6EAF1))),
    ),
    child: Row(
      children: [
        if (MediaQuery.sizeOf(context).width < 900) const Brand(),
        const Spacer(),
        const SizedBox(width: 12),
        Tooltip(
          message: 'Profile',
          child: InkWell(
            onTap: onProfileTap,
            customBorder: const CircleBorder(),
            child: const CircleAvatar(
              backgroundColor: Color(0xFFEAF0FF),
              child: Icon(Icons.person_outline_rounded, color: blue),
            ),
          ),
        ),
      ],
    ),
  );
}

class Brand extends StatelessWidget {
  final bool light;
  const Brand({super.key, this.light = false});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 31,
        height: 31,
        decoration: BoxDecoration(
          color: blue,
          borderRadius: BorderRadius.circular(9),
        ),
        child: const Icon(Icons.link_rounded, color: Colors.white, size: 19),
      ),
      const SizedBox(width: 9),
      Text(
        'LinkPadi',
        style: TextStyle(
          fontSize: 19,
          color: light ? Colors.white : navy,
          fontWeight: FontWeight.w800,
        ),
      ),
    ],
  );
}

class NavItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;
  const NavItem({
    super.key,
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Material(
      color: selected ? const Color(0xFF31466D) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 12),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? Colors.white : const Color(0xFFB7C1D4),
              ),
              const SizedBox(width: 13),
              Text(
                title,
                style: TextStyle(
                  color: selected ? Colors.white : const Color(0xFFB7C1D4),
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class Panel extends StatelessWidget {
  final Widget child;
  final Color color;
  const Panel({super.key, required this.child, this.color = Colors.white});
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 23),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(17),
      boxShadow: color == Colors.white
          ? [
              BoxShadow(
                color: navy.withValues(alpha: .04),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ]
          : null,
    ),
    child: child,
  );
}

class SectionHeading extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  const SectionHeading({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFEAF0FF),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: blue),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 19,
                color: navy,
              ),
            ),
            const SizedBox(height: 3),
            Text(subtitle, style: const TextStyle(color: muted, height: 1.3)),
          ],
        ),
      ),
    ],
  );
}

class HowItWorks extends StatelessWidget {
  const HowItWorks({super.key});
  @override
  Widget build(BuildContext context) => const Panel(
    color: navy,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'How it works',
          style: TextStyle(
            fontSize: 21,
            color: Colors.white,
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: 21),
        StepItem(
          number: '01',
          title: 'Register',
          text: 'Choose your bank and copy the account number.',
        ),
        StepItem(
          number: '02',
          title: 'Make payment',
          text: 'Pay the assigned amount and upload your receipt.',
        ),
        StepItem(
          number: '03',
          title: 'Refer & earn',
          text: 'Referral tracking is not available yet.',
        ),
      ],
    ),
  );
}

class StepItem extends StatelessWidget {
  final String number, title, text;
  const StepItem({
    super.key,
    required this.number,
    required this.title,
    required this.text,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          number,
          style: const TextStyle(
            color: Color(0xFF82A0FF),
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                text,
                style: const TextStyle(
                  color: Color(0xFFC0CADE),
                  height: 1.35,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class MetricCard extends StatelessWidget {
  final String title, value;
  final IconData icon;
  final Color color;
  const MetricCard({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 250,
    child: Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            backgroundColor: color.withValues(alpha: .13),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(height: 14),
          Text(title, style: const TextStyle(color: muted, fontSize: 13)),
          const SizedBox(height: 4),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: navy,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    ),
  );
}

class StatusChip extends StatelessWidget {
  final String label;
  final Color color;
  const StatusChip({super.key, required this.label, required this.color});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .13),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12),
    ),
  );
}

class EmptyState extends StatelessWidget {
  final String text;
  const EmptyState({super.key, required this.text});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Center(
      child: Text(text, style: const TextStyle(color: muted)),
    ),
  );
}

InputDecoration fieldDecoration(String hint) => InputDecoration(
  hintText: hint,
  hintStyle: const TextStyle(color: Color(0xFF9AA5B7)),
  filled: true,
  fillColor: const Color(0xFFFBFCFE),
  contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 16),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: Color(0xFFDCE2EF)),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: Color(0xFFDCE2EF)),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: blue, width: 1.5),
  ),
);

final primaryButton = FilledButton.styleFrom(
  minimumSize: const Size(double.infinity, 50),
  backgroundColor: blue,
  foregroundColor: Colors.white,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  textStyle: const TextStyle(fontWeight: FontWeight.w700),
);
