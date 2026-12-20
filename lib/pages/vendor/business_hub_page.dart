import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/storage_service.dart';
import '../../services/user_facing_errors.dart';
import '../../services/vendor_service.dart';
import '../../services/wallet_service.dart';
import '../../widgets/cached_image.dart';
import '../../widgets/loading_button.dart';
import '../../widgets/payment_ui.dart';
import '../admin/admin_hub_page.dart';
import 'admin_ads_page.dart';
import 'promotion_wizard_page.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// Body of the app's vendor "Business" tab.
///
/// Renders inside the host Scaffold/IndexedStack, so it never creates its own
/// [Scaffold] or [AppBar]. It shows a section switcher (Shop, Products,
/// Promotions, Analytics, Settings) and the active section below it.
class BusinessHub extends StatefulWidget {
  const BusinessHub({
    super.key,
    required this.client,
    this.universityId,
    this.universityName = '',
    required this.onSell,
    this.onOpenWants,
  });

  final SupabaseClient client;
  final String? universityId;
  final String universityName;
  final VoidCallback onSell;

  /// Opens the campus Wants board from the Business hub.
  final VoidCallback? onOpenWants;

  @override
  State<BusinessHub> createState() => _BusinessHubState();
}

class _BusinessHubState extends State<BusinessHub> {
  static const _sections = [
    'Shop',
    'Products',
    'Promotions',
    'Analytics',
    'Settings',
  ];

  late final VendorService _vendor = VendorService(client: widget.client);
  late final StorageService _storage = StorageService(client: widget.client);

  final _nameController = TextEditingController();
  final _aboutController = TextEditingController();
  final _phoneController = TextEditingController();
  final _whatsappController = TextEditingController();
  final _hoursController = TextEditingController();

  VendorShop? _shop;
  List<VendorProduct> _products = const [];
  List<VendorCampaignStat> _stats = const [];
  List<VendorCampaignActivityPoint> _campaignActivity = const [];
  Timer? _analyticsRefreshTimer;
  DateTime? _analyticsUpdatedAt;
  String? _analyticsError;
  bool _refreshingAnalytics = false;
  bool _isAdmin = false;
  bool _loading = true;
  bool _busy = false;
  String? _busyProductId;
  String? _busyCampaignId;
  String _section = 'Shop';

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
    _analyticsRefreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_section == 'Analytics') unawaited(_refreshAnalytics());
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _aboutController.dispose();
    _phoneController.dispose();
    _whatsappController.dispose();
    _hoursController.dispose();
    _analyticsRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final shop = await _vendor.myShop();
      final products = await _vendor.myProducts();
      final stats = await _vendor.campaignStats();
      List<VendorCampaignActivityPoint> activity = const [];
      String? activityError;
      try {
        activity = await _vendor.campaignActivity();
      } catch (error) {
        activityError = userFacingError(
          error,
          fallback: 'Could not load campaign analytics. Please try again.',
        );
      }
      final isAdmin = await _vendor.isAdmin();
      if (!mounted) return;
      setState(() {
        _shop = shop;
        _products = products;
        _stats = stats;
        _campaignActivity = activity;
        _analyticsError = activityError;
        _analyticsUpdatedAt = DateTime.now();
        _isAdmin = isAdmin;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMessage(
        userFacingError(
          error,
          fallback: 'Could not load your business. Please try again.',
        ),
      );
    }
  }

  Future<void> _refreshAnalytics() async {
    if (_refreshingAnalytics) return;
    _refreshingAnalytics = true;
    try {
      final stats = await _vendor.campaignStats();
      final activity = await _vendor.campaignActivity();
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _campaignActivity = activity;
        _analyticsError = null;
        _analyticsUpdatedAt = DateTime.now();
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _analyticsError = userFacingError(
            error,
            fallback: 'Could not refresh campaign analytics. Please try again.',
          ),
        );
      }
    } finally {
      _refreshingAnalytics = false;
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _formatInt(int value) {
    final digits = value.abs().toString();
    final buffer = StringBuffer(value < 0 ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }

  TextStyle? get _subtle => Theme.of(context).textTheme.bodyMedium?.copyWith(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );

  // --- Shop actions -------------------------------------------------------

  Future<void> _saveShop() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      _showMessage('Enter a shop name.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _vendor.upsertShop(
        name: name,
        about: _aboutController.text.trim(),
        phone: _nonEmpty(_phoneController.text),
        whatsapp: _nonEmpty(_whatsappController.text),
        hours: _nonEmpty(_hoursController.text),
        universityId: widget.universityId,
      );
      if (!mounted) return;
      _showMessage(_shop == null ? 'Shop created.' : 'Shop updated.');
      await _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage(
        userFacingError(error, fallback: 'Could not save the shop. Try again.'),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _nonEmpty(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _openEditSheet() async {
    final shop = _shop;
    if (shop == null) return;
    _nameController.text = shop.name;
    _aboutController.text = shop.about;
    _phoneController.text = shop.phone ?? '';
    _whatsappController.text = shop.whatsapp ?? '';
    _hoursController.text = shop.hours ?? '';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Edit shop details',
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 16),
              ..._shopFormFields(),
              const SizedBox(height: 20),
              CampyLoadingButton(
                label: 'Save changes',
                onPressed: () async {
                  await _saveShop();
                  if (sheetContext.mounted) {
                    Navigator.of(sheetContext).pop();
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _changeMedia({required bool isLogo}) async {
    final shop = _shop;
    final user = widget.client.auth.currentUser;
    if (shop == null || user == null) return;

    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 85,
    );
    if (file == null) return;

    try {
      final bytes = await file.readAsBytes();
      final path = _storage.buildPath(
        userId: user.id,
        folder: 'shop',
        name: '${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      final stored = await _storage.upload(
        path: path,
        bytes: bytes,
        contentType: 'image/jpeg',
      );
      await _vendor.updateShopMedia(
        shopId: shop.id,
        logoPath: isLogo ? stored : null,
        bannerPath: isLogo ? null : stored,
      );
      if (!mounted) return;
      _showMessage(isLogo ? 'Logo updated.' : 'Banner updated.');
      await _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage(
        userFacingError(
          error,
          fallback: 'Could not upload the image. Please try again.',
        ),
      );
    }
  }

  Future<void> _deleteShop() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete shop?'),
        content: const Text(
          'This removes your vendor storefront. Your account and listings remain available.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await _vendor.deleteShop();
      if (!mounted) return;
      _showMessage('Shop deleted.');
      await _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage(
        userFacingError(
          error,
          fallback: 'Could not delete the shop. Try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteProduct(VendorProduct product) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete product?'),
        content: Text('Remove ${product.title} from the marketplace?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busyProductId = product.id);
    try {
      await _vendor.deleteListing(product.id);
      if (!mounted) return;
      _showMessage('Product deleted.');
      await _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage(
        userFacingError(
          error,
          fallback: 'Could not delete the product. Please try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busyProductId = null);
    }
  }

  Future<void> _setProductPromotion(VendorProduct product) async {
    final controller = TextEditingController(
      text: product.discountPercent?.toString() ?? '',
    );
    final formKey = GlobalKey<FormState>();
    final selectedPercent = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          product.discountPercent == null
              ? 'Set a sale discount'
              : 'Update sale discount',
        ),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Discount percentage',
              suffixText: '%',
              helperText: 'Enter a value from 1 to 100',
            ),
            validator: (value) {
              final percent = int.tryParse(value?.trim() ?? '');
              if (percent == null || percent < 1 || percent > 100) {
                return 'Enter a whole percentage from 1 to 100.';
              }
              return null;
            },
          ),
        ),
        actions: [
          if (product.discountPercent != null)
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(0),
              child: const Text('Remove discount'),
            ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() != true) return;
              Navigator.of(
                dialogContext,
              ).pop(int.parse(controller.text.trim()));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (selectedPercent == null || !mounted) return;

    setState(() => _busyProductId = product.id);
    try {
      await _vendor.setListingPromotion(
        listingId: product.id,
        discountPercent: selectedPercent == 0 ? null : selectedPercent,
      );
      if (!mounted) return;
      _showMessage(
        selectedPercent == 0
            ? 'Discount removed from ${product.title}.'
            : '${product.title} is now $selectedPercent% off.',
      );
      await _reload();
    } catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(
            error,
            fallback: 'Could not update the discount. Please try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyProductId = null);
    }
  }

  Future<void> _requestVerification() async {
    try {
      await _vendor.submitVerification();
      if (!mounted) return;
      _showMessage('Verification requested.');
      await _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage(
        userFacingError(
          error,
          fallback: 'Could not request verification. Please try again.',
        ),
      );
    }
  }

  // --- Product actions ----------------------------------------------------

  Future<void> _advertiseProduct(VendorProduct product) async {
    if (!product.isAdvertisable) {
      _showMessage('This product is out of stock and cannot be advertised.');
      return;
    }

    const tiers = productSpotlightAdTiersUgx;
    var includeSpotlight = true;
    var includePopup = false;
    int? selectedTier;
    final selection = await showModalBottomSheet<({bool spotlight, bool popup, int? tier})>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Advertise ${product.title}',
                    style: Theme.of(sheetContext).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Choose a home top ad, a popup, or both. Ads run for 72 hours.',
                    style: _subtle,
                  ),
                  const SizedBox(height: 14),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: includeSpotlight,
                    title: const Text('Home top ad'),
                    subtitle: const Text('Rotating tile on the home page'),
                    onChanged: (value) => setSheetState(() {
                      includeSpotlight = value ?? false;
                      if (!includeSpotlight) selectedTier = null;
                    }),
                  ),
                  if (includeSpotlight) ...[
                    for (final price in tiers)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton(
                          onPressed: () =>
                              setSheetState(() => selectedTier = price),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: selectedTier == price
                                ? _orange.withValues(alpha: 0.10)
                                : null,
                            side: BorderSide(
                              color: selectedTier == price
                                  ? _orange
                                  : Colors.grey.shade300,
                            ),
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 14,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  price == 2000
                                      ? 'Top priority'
                                      : price == 1500
                                      ? 'High priority'
                                      : 'Standard priority',
                                  textAlign: TextAlign.left,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              Text(
                                'UGX ${_formatInt(price)}',
                                style: const TextStyle(
                                  color: _orange,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: includePopup,
                    title: const Text('Popup ad'),
                    subtitle: Text(
                      'Shown on app open · UGX ${_formatInt(popupProductAdPriceUgx)} · Up to 4 active ads',
                    ),
                    onChanged: (value) =>
                        setSheetState(() => includePopup = value ?? false),
                  ),
                  if (includeSpotlight && includePopup) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Bundle discount: 5%',
                      style: TextStyle(
                        color: Colors.green.shade700,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                  if ((!includeSpotlight || selectedTier != null) &&
                      (includeSpotlight || includePopup))
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 12),
                      child: Text(
                        'Total: UGX ${_formatInt(calculateProductAdvertisingTotalUgx(spotlightTierUgx: includeSpotlight ? selectedTier : null, includeSpotlight: includeSpotlight, includePopup: includePopup))}',
                        style: Theme.of(sheetContext).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w900),
                      ),
                    ),
                  FilledButton(
                    onPressed:
                        (!includeSpotlight && !includePopup) ||
                            (includeSpotlight && selectedTier == null)
                        ? null
                        : () => Navigator.of(sheetContext).pop((
                            spotlight: includeSpotlight,
                            popup: includePopup,
                            tier: includeSpotlight ? selectedTier : null,
                          )),
                    child: const Text('Continue'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (selection == null || !mounted) return;
    final totalUgx = calculateProductAdvertisingTotalUgx(
      spotlightTierUgx: selection.tier,
      includeSpotlight: selection.spotlight,
      includePopup: selection.popup,
    );

    final payment = await showPaymentMethodSheet(
      context,
      client: widget.client,
      amountUgx: totalUgx,
      title: 'Advertise ${product.title}',
    );
    if (payment == null || !mounted) return;

    String? pin;
    if (payment.method == PaymentMethod.wallet) {
      final ready = await ensureWalletPin(context, client: widget.client);
      if (!ready || !mounted) return;
      pin = await promptWalletPin(
        context,
        client: widget.client,
        purpose: 'Advertise ${product.title}',
        amountUgx: totalUgx,
      );
      if (pin == null || !mounted) return;
    }

    final mobileMoneyReference = payment.method == PaymentMethod.mobileMoney
        ? 'CAMPY-AD-${product.id}-${DateTime.now().microsecondsSinceEpoch}'
        : null;
    setState(() => _busyProductId = product.id);
    try {
      if (payment.method == PaymentMethod.wallet) {
        await _vendor.advertiseListing(
          listingId: product.id,
          tierUgx: selection.tier,
          includeSpotlight: selection.spotlight,
          includePopup: selection.popup,
          pin: pin!,
        );
      } else {
        final response = await widget.client.functions.invoke(
          'ssentezo-gateway',
          body: {
            'action': 'advertise',
            'listingId': product.id,
            'tierUgx': selection.tier,
            'includeSpotlight': selection.spotlight,
            'includePopup': selection.popup,
            'externalReference': mobileMoneyReference,
            'msisdn': payment.phone,
            'name': '',
          },
        );
        final data = response.data;
        final result = data is Map ? data['result'] : null;
        final resultData = result is Map ? result['data'] : null;
        final status = resultData is Map
            ? resultData['transactionStatus']?.toString()
            : null;
        if (status != 'SUCCEEDED') {
          if (mounted) {
            _showMessage(
              status == 'PENDING'
                  ? 'Your mobile money payment is processing. Do not retry yet. Reference: $mobileMoneyReference'
                  : 'Mobile money payment was not completed. Please try again.',
            );
          }
          return;
        }
      }
      if (!mounted) return;
      _showMessage('${product.title} advertising is live for 72 hours.');
      await _reload();
    } catch (error) {
      if (!mounted) return;
      final message = userFacingError(
        error,
        fallback: 'Could not advertise the listing. Please try again.',
      );
      _showMessage(
        mobileMoneyReference == null
            ? message
            : '$message If payment may have gone through, check with your mobile money provider before retrying. Reference: $mobileMoneyReference',
      );
    } finally {
      if (mounted) setState(() => _busyProductId = null);
    }
  }

  // --- Promotion actions --------------------------------------------------

  Future<void> _openPromotionWizard() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PromotionWizardPage(
          client: widget.client,
          universityId: widget.universityId,
        ),
      ),
    );
    if (created == true && mounted) await _reload();
  }

  Future<void> _setCampaignStatus(String campaignId, String status) async {
    setState(() => _busyCampaignId = campaignId);
    try {
      await _vendor.setCampaignStatus(campaignId, status);
      if (!mounted) return;
      await _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage(
        userFacingError(
          error,
          fallback: 'Could not update the promotion. Please try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busyCampaignId = null);
    }
  }

  // --- Admin --------------------------------------------------------------

  Future<void> _openAdminAds() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AdminAdsPage(client: widget.client),
      ),
    );
  }

  Future<void> _openAdminHub() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AdminHubPage(client: widget.client),
      ),
    );
  }

  // --- Build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1050),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
          children: [
            Text(
              'Business',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Manage your shop, products, promotions and performance.',
              style: _subtle,
            ),
            const SizedBox(height: 16),
            _sectionSwitcher(),
            const SizedBox(height: 20),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              _currentSection(),
          ],
        ),
      ),
    );
  }

  Widget _sectionSwitcher() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final section in _sections)
        ChoiceChip(
          label: Text(section),
          selected: _section == section,
          onSelected: (_) {
            setState(() => _section = section);
            if (section == 'Analytics') unawaited(_refreshAnalytics());
          },
        ),
    ],
  );

  Widget _currentSection() {
    switch (_section) {
      case 'Products':
        return _productsSection();
      case 'Promotions':
        return _promotionsSection();
      case 'Analytics':
        return _analyticsSection();
      case 'Settings':
        return _settingsSection();
      case 'Shop':
      default:
        return _shopSection();
    }
  }

  // --- Shop ---------------------------------------------------------------

  Widget _shopSection() {
    final shop = _shop;
    return shop == null ? _createShopCard() : _shopCard(shop);
  }

  List<Widget> _shopFormFields() => [
    TextField(
      controller: _nameController,
      textCapitalization: TextCapitalization.words,
      decoration: const InputDecoration(
        labelText: 'Shop name',
        prefixIcon: Icon(Icons.storefront_outlined),
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _aboutController,
      maxLines: 3,
      decoration: const InputDecoration(
        labelText: 'About',
        alignLabelWithHint: true,
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _phoneController,
      keyboardType: TextInputType.phone,
      decoration: const InputDecoration(labelText: 'Phone'),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _whatsappController,
      keyboardType: TextInputType.phone,
      decoration: const InputDecoration(labelText: 'WhatsApp'),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _hoursController,
      decoration: const InputDecoration(
        labelText: 'Opening hours',
        hintText: 'e.g. Mon–Sat, 8am–6pm',
      ),
    ),
  ];

  Widget _createShopCard() {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Set up your shop',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Add your details so students can find and contact you.',
              style: _subtle,
            ),
            const SizedBox(height: 16),
            ..._shopFormFields(),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _saveShop,
              child: _busy ? _spinner : const Text('Create shop'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shopCard(VendorShop shop) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (shop.bannerPath != null && shop.bannerPath!.isNotEmpty) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 3 / 1,
                  child: CampyImage(
                    _storage.publicUrl(shop.bannerPath!),
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: _orange.withValues(alpha: 0.12),
                  backgroundImage: shop.logoPath != null
                      ? campyImageProvider(_storage.publicUrl(shop.logoPath!))
                      : null,
                  child: shop.logoPath == null
                      ? const Icon(Icons.storefront, color: _orange)
                      : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shop.name,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _shopStatusChip(shop.status),
                    ],
                  ),
                ),
              ],
            ),
            if (shop.about.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(shop.about, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 12),
            if (_nonEmpty(shop.phone ?? '') != null)
              _contactLine(Icons.call_outlined, shop.phone!),
            if (_nonEmpty(shop.whatsapp ?? '') != null)
              _contactLine(Icons.chat_outlined, shop.whatsapp!),
            if (_nonEmpty(shop.hours ?? '') != null)
              _contactLine(Icons.schedule_outlined, shop.hours!),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _openEditSheet,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit details'),
                ),
                CampyLoadingButton(
                  label: 'Change logo',
                  icon: Icons.image_outlined,
                  filled: false,
                  expand: false,
                  onPressed: () => _changeMedia(isLogo: true),
                ),
                CampyLoadingButton(
                  label: 'Change banner',
                  icon: Icons.wallpaper_outlined,
                  filled: false,
                  expand: false,
                  onPressed: () => _changeMedia(isLogo: false),
                ),
                if (shop.status == 'unverified')
                  CampyLoadingButton(
                    label: 'Request verification',
                    icon: Icons.verified_outlined,
                    expand: false,
                    onPressed: _requestVerification,
                  ),
                CampyLoadingButton(
                  label: 'Delete store',
                  icon: Icons.delete_outline_rounded,
                  filled: false,
                  expand: false,
                  onPressed: _deleteShop,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _contactLine(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: _teal),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    ),
  );

  // --- Products -----------------------------------------------------------

  Widget _productsSection() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'My products (${_products.length})',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: widget.onSell,
              icon: const Icon(Icons.add),
              label: const Text('New product'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_products.isEmpty)
          _emptyState(
            Icons.inventory_2_outlined,
            'No products yet',
            'List an item to start selling around campus.',
          )
        else
          for (final product in _products) ...[
            _productTile(product),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _productTile(VendorProduct product) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        product.title,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                    if (product.isBoosted) _promotedBadge(),
                    if (product.discountPercent != null)
                      _saleBadge(product.discountPercent!),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${product.priceLabel} · ${product.quantityAvailable} in stock',
                  style: _subtle,
                ),
              ],
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: _busyProductId == product.id
                    ? null
                    : () => _setProductPromotion(product),
                child: Text(
                  product.discountPercent == null
                      ? 'Set discount'
                      : 'Edit ${product.discountPercent}% off',
                ),
              ),
              TextButton(
                onPressed:
                    _busyProductId == product.id || !product.isAdvertisable
                    ? null
                    : () => _advertiseProduct(product),
                child: _busyProductId == product.id
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        product.isAdvertisable
                            ? 'Advertise · 72 hours'
                            : 'Out of stock',
                      ),
              ),
              TextButton(
                onPressed: _busyProductId == product.id
                    ? null
                    : () => _deleteProduct(product),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: const Text('Delete'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _promotedBadge() => Container(
    margin: const EdgeInsets.only(left: 8),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: _orange.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(20),
    ),
    child: const Text(
      'Promoted',
      style: TextStyle(
        color: _orange,
        fontWeight: FontWeight.w800,
        fontSize: 11,
      ),
    ),
  );

  Widget _saleBadge(int percent) => Container(
    margin: const EdgeInsets.only(left: 6),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xFFFF7043), Color(0xFFE53935)],
      ),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      '$percent% OFF',
      style: const TextStyle(
        color: Colors.white,
        fontSize: 10,
        fontWeight: FontWeight.w900,
      ),
    ),
  );

  // --- Promotions ---------------------------------------------------------

  Widget _promotionsSection() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Promotions',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: _openPromotionWizard,
              icon: const Icon(Icons.add),
              label: const Text('Create promotion'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_stats.isEmpty)
          _emptyState(
            Icons.campaign_outlined,
            'No promotions yet',
            'Promote a listing or your shop to reach more students.',
          )
        else
          for (final stat in _stats) ...[
            _campaignCard(stat),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _campaignCard(VendorCampaignStat stat) {
    final theme = Theme.of(context);
    final surfaceLabel = _surfaceLabel(stat.surface);
    final heading = stat.title.isEmpty ? surfaceLabel : stat.title;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    heading,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                _campaignStatusChip(stat.status),
              ],
            ),
            if (stat.title.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(surfaceLabel, style: _subtle),
            ],
            const SizedBox(height: 6),
            Text(
              '${_formatInt(stat.impressions)} views · '
              '${_formatInt(stat.clicks)} clicks · '
              '${(stat.ctr * 100).toStringAsFixed(1)}% CTR',
              style: theme.textTheme.bodyMedium,
            ),
            if (stat.status == 'active')
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busyCampaignId == stat.campaignId
                      ? null
                      : () => _setCampaignStatus(stat.campaignId, 'paused'),
                  child: _busyCampaignId == stat.campaignId
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Pause'),
                ),
              )
            else if (stat.status == 'paused')
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busyCampaignId == stat.campaignId
                      ? null
                      : () => _setCampaignStatus(stat.campaignId, 'active'),
                  child: _busyCampaignId == stat.campaignId
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Resume'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _surfaceLabel(String surface) {
    switch (surface) {
      case 'boost':
        return 'Sponsored listing';
      case 'banner':
        return 'Home banner';
      case 'spotlight':
        return 'Home spotlight';
      case 'popup':
        return 'Popup';
      case 'featured_vendor':
        return 'Featured shop';
      case 'category_pin':
        return 'Category pin';
      case 'promo_notification':
        return 'Promo notification';
      default:
        return surface.isEmpty ? 'Promotion' : surface;
    }
  }

  // --- Analytics ----------------------------------------------------------

  Widget _analyticsSection() {
    final impressions = _stats.fold<int>(0, (sum, s) => sum + s.impressions);
    final clicks = _stats.fold<int>(0, (sum, s) => sum + s.clicks);
    final ctr = impressions == 0 ? 0.0 : clicks / impressions;
    final active = _stats.where((s) => s.status == 'active').length;
    final updatedAt = _analyticsUpdatedAt;
    final updatedLabel = updatedAt == null
        ? 'Waiting for first update'
        : 'Updated ${TimeOfDay.fromDateTime(updatedAt).format(context)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [_navy, _teal],
            ),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Promotion performance',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Campaign engagement over the last 24 hours',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      updatedLabel,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 8, color: Color(0xFF8BF0BD)),
                    SizedBox(width: 6),
                    Text(
                      'LIVE',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_analyticsError != null) ...[
          _warningCard('Live analytics unavailable', _analyticsError!),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _statCard(_formatInt(impressions), 'Impressions', Icons.visibility),
            _statCard(_formatInt(clicks), 'Clicks', Icons.ads_click),
            _statCard(
              '${(ctr * 100).toStringAsFixed(1)}%',
              'Click-through rate',
              Icons.trending_up,
            ),
            _statCard('$active', 'Active campaigns', Icons.campaign_outlined),
          ],
        ),
        const SizedBox(height: 14),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Engagement timeline',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w900),
                      ),
                    ),
                    const Text(
                      '24 HOURS',
                      style: TextStyle(
                        color: _teal,
                        fontWeight: FontWeight.w900,
                        fontSize: 10,
                        letterSpacing: 0.7,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Impressions and clicks, refreshed every 15 seconds',
                  style: _subtle,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _chartLegend('Impressions', _orange),
                    const SizedBox(width: 18),
                    _chartLegend('Clicks', _teal),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 174,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _CampaignActivityPainter(
                      points: _campaignActivity,
                      gridColor: Theme.of(context).colorScheme.outlineVariant,
                      labelColor: Theme.of(
                        context,
                      ).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('24h ago', style: TextStyle(fontSize: 11)),
                    Text('12h ago', style: TextStyle(fontSize: 11)),
                    Text('Now', style: TextStyle(fontSize: 11)),
                  ],
                ),
                if (_stats.isEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Your promotion views and clicks will appear here as soon as people engage.',
                    style: _subtle,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _chartLegend(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontSize: 12)),
    ],
  );

  Widget _statCard(String value, String label, IconData icon) {
    final theme = Theme.of(context);
    return Container(
      width: 175,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: _navy.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: _teal),
          const SizedBox(height: 9),
          Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
              color: _orange,
            ),
          ),
          const SizedBox(height: 4),
          Text(label, style: _subtle),
        ],
      ),
    );
  }

  // --- Settings -----------------------------------------------------------

  Widget _settingsSection() {
    final theme = Theme.of(context);
    final shop = _shop;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (shop != null && shop.isSuspended) ...[
          _warningCard(
            'Your shop is suspended',
            'Selling and promotions are paused. Contact Campy support to resolve this.',
          ),
          const SizedBox(height: 12),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Business view',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'You are signed in with a vendor account. Shop tools, '
                  'promotions and performance live in this tab.',
                  style: _subtle,
                ),
                if (shop != null) ...[
                  const SizedBox(height: 12),
                  _contactLine(Icons.storefront_outlined, shop.name),
                  _contactLine(
                    Icons.verified_outlined,
                    'Status: ${_shopStatusLabel(shop.status)}',
                  ),
                ],
              ],
            ),
          ),
        ),
        if (widget.onOpenWants != null) ...[
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.forum_outlined, color: _teal),
                  title: const Text(
                    'Wants board',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                  subtitle: const Text(
                    'See what your campus is looking for.',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: widget.onOpenWants,
                ),
              ],
            ),
          ),
        ],
        if (_isAdmin) ...[
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.shield_outlined, color: _navy),
              title: const Text(
                'Campy admin hub',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: const Text(
                'Verify members and vendors, review platform analytics.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openAdminHub,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.fact_check_outlined, color: _navy),
              title: const Text(
                'Review ad submissions',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: const Text('Approve or reject vendor promotions.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openAdminAds,
            ),
          ),
        ],
      ],
    );
  }

  Widget _warningCard(String title, String message) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.red.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.red.withValues(alpha: 0.4)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.red),
            const SizedBox(width: 8),
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                color: Colors.red,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(message, style: Theme.of(context).textTheme.bodyMedium),
      ],
    ),
  );

  // --- Shared helpers -----------------------------------------------------

  Widget _emptyState(IconData icon, String title, String message) => Card(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Icon(icon, size: 36, color: _teal),
          const SizedBox(height: 8),
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w900),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(message, textAlign: TextAlign.center, style: _subtle),
        ],
      ),
    ),
  );

  Widget _chip(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
    ),
  );

  Widget _shopStatusChip(String status) {
    switch (status) {
      case 'verified':
        return _chip('Verified', Colors.green);
      case 'pending':
        return _chip('Pending review', Colors.amber);
      case 'suspended':
        return _chip('Suspended', Colors.red);
      default:
        return _chip('Unverified', Colors.grey);
    }
  }

  Widget _campaignStatusChip(String status) {
    switch (status) {
      case 'active':
        return _chip('Active', Colors.green);
      case 'paused':
        return _chip('Paused', Colors.amber);
      case 'pending':
        return _chip('Pending review', Colors.amber);
      case 'rejected':
        return _chip('Rejected', Colors.red);
      default:
        return _chip(status.isEmpty ? 'Draft' : status, Colors.grey);
    }
  }

  String _shopStatusLabel(String status) {
    switch (status) {
      case 'verified':
        return 'Verified';
      case 'pending':
        return 'Pending review';
      case 'suspended':
        return 'Suspended';
      default:
        return 'Unverified';
    }
  }

  Widget get _spinner => const SizedBox(
    width: 20,
    height: 20,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}

class _CampaignActivityPainter extends CustomPainter {
  const _CampaignActivityPainter({
    required this.points,
    required this.gridColor,
    required this.labelColor,
  });

  final List<VendorCampaignActivityPoint> points;
  final Color gridColor;
  final Color labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 34.0;
    const right = 8.0;
    const top = 10.0;
    const bottom = 10.0;
    final plot = Rect.fromLTRB(
      left,
      top,
      size.width - right,
      size.height - bottom,
    );
    if (plot.width <= 0 || plot.height <= 0) return;

    var maxValue = 1;
    for (final point in points) {
      if (point.impressions > maxValue) maxValue = point.impressions;
      if (point.clicks > maxValue) maxValue = point.clicks;
    }

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (var line = 0; line <= 4; line++) {
      final y = plot.top + plot.height * line / 4;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      if (line.isEven) {
        final value = (maxValue * (4 - line) / 4).round();
        final painter = TextPainter(
          text: TextSpan(
            text: '$value',
            style: TextStyle(color: labelColor, fontSize: 9),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        painter.paint(canvas, Offset(0, y - painter.height / 2));
      }
    }
    if (points.isEmpty) return;

    final impressionPath = _seriesPath(
      plot,
      points.map((point) => point.impressions).toList(growable: false),
      maxValue,
    );
    final clickPath = _seriesPath(
      plot,
      points.map((point) => point.clicks).toList(growable: false),
      maxValue,
    );
    if (points.length > 1) {
      final area = Path.from(impressionPath)
        ..lineTo(plot.right, plot.bottom)
        ..lineTo(plot.left, plot.bottom)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x33F36B21), Color(0x00F36B21)],
          ).createShader(plot),
      );
    }
    canvas.drawPath(
      impressionPath,
      Paint()
        ..color = _orange
        ..strokeWidth = 2.8
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      clickPath,
      Paint()
        ..color = _teal
        ..strokeWidth = 2.8
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  Path _seriesPath(Rect plot, List<int> values, int maxValue) {
    final path = Path();
    for (var index = 0; index < values.length; index++) {
      final x = values.length == 1
          ? plot.center.dx
          : plot.left + plot.width * index / (values.length - 1);
      final y = plot.bottom - plot.height * values[index] / maxValue;
      if (index == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path;
  }

  @override
  bool shouldRepaint(covariant _CampaignActivityPainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.labelColor != labelColor;
}
