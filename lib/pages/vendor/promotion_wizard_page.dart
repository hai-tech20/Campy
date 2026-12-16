import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/storage_service.dart';
import '../../services/vendor_service.dart';
import '../../widgets/cached_image.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// One selectable ad surface shown on the "Placement & creative" step.
class _SurfaceOption {
  const _SurfaceOption(this.value, this.name, this.description, this.icon);

  final String value;
  final String name;
  final String description;
  final IconData icon;
}

const List<_SurfaceOption> _surfaces = [
  _SurfaceOption(
    'boost',
    'Sponsored listing',
    'Pin a product to the top of the marketplace.',
    Icons.trending_up,
  ),
  _SurfaceOption(
    'banner',
    'Home banner',
    'Image banner at the top of the home feed.',
    Icons.view_carousel_outlined,
  ),
  _SurfaceOption(
    'spotlight',
    'Home spotlight',
    'Rotating promo tile on the home feed for your offer.',
    Icons.campaign_outlined,
  ),
  _SurfaceOption(
    'popup',
    'Popup',
    'A modal offer on app open.',
    Icons.chat_bubble_outline,
  ),
  _SurfaceOption(
    'featured_vendor',
    'Featured shop',
    'A shop spotlight card.',
    Icons.storefront_outlined,
  ),
  _SurfaceOption(
    'category_pin',
    'Category pin',
    'Pin to the top of one category.',
    Icons.push_pin_outlined,
  ),
  _SurfaceOption(
    'promo_notification',
    'Promo notification',
    'An in-app promo message.',
    Icons.notifications_none,
  ),
];

const Map<String, String> _goals = {
  'views': 'More views',
  'chats': 'More chats',
  'orders': 'More orders',
};

/// A 5-step wizard for creating a promotional campaign: goal, placement &
/// creative, audience, schedule & budget, then review and submit.
///
/// The final [VendorService.createCampaign] call is a security-definer RPC, so
/// the campaign always lands in the admin review queue. On success this page
/// pops with `true`.
class PromotionWizardPage extends StatefulWidget {
  const PromotionWizardPage({
    super.key,
    required this.client,
    this.universityId,
    this.defaultListingId,
  });

  final SupabaseClient client;
  final String? universityId;
  final String? defaultListingId;

  @override
  State<PromotionWizardPage> createState() => _PromotionWizardPageState();
}

class _PromotionWizardPageState extends State<PromotionWizardPage> {
  static const List<String> _stepTitles = [
    'Goal',
    'Placement & creative',
    'Audience',
    'Schedule & budget',
    'Review & submit',
  ];

  late final VendorService _service = VendorService(client: widget.client);
  late final StorageService _storage = StorageService(client: widget.client);

  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();
  final _ctaController = TextEditingController();
  final _budgetController = TextEditingController();
  final _dailyCapController = TextEditingController();

  int _currentStep = 0;
  int _priority = 0;
  String? _goal;
  String? _surface;
  String? _imagePath;
  String _audience = 'all';
  DateTime? _startAt;
  DateTime? _endAt;

  String? _selectedProductId;
  List<VendorProduct> _products = const [];
  bool _loadingProducts = true;
  bool _uploadingImage = false;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _selectedProductId = widget.defaultListingId;
    _audience = widget.universityId != null ? 'my' : 'all';
    _loadProducts();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _ctaController.dispose();
    _budgetController.dispose();
    _dailyCapController.dispose();
    super.dispose();
  }

  Future<void> _loadProducts() async {
    try {
      final products = await _service.myProducts();
      if (!mounted) return;
      setState(() {
        _products = products;
        _loadingProducts = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingProducts = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _setGoal(String goal) {
    setState(() {
      _goal = goal;
      switch (goal) {
        case 'views':
          _priority = 0;
          _surface ??= 'banner';
        case 'chats':
          _priority = 1;
          _surface ??= 'promo_notification';
        case 'orders':
          _priority = 2;
          _surface ??= 'boost';
      }
    });
  }

  String _formatDateTime(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '${date.year}-$month-$day $hour:$minute';
  }

  String? _validateStep(int step) {
    switch (step) {
      case 0:
        if (_goal == null) {
          return 'Choose what you want this promotion to achieve.';
        }
      case 1:
        if (_surface == null) {
          return 'Choose where your promotion should appear.';
        }
        if (_titleController.text.trim().isEmpty) {
          return 'Add a title for your promotion.';
        }
        if (_surface == 'boost' && _selectedProductId == null) {
          return 'Pick a product to sponsor.';
        }
      case 3:
        if (_startAt == null) return 'Pick a start date.';
        if (_endAt == null) return 'Pick an end date.';
        if (!_endAt!.isAfter(_startAt!)) {
          return 'The end date must be after the start date.';
        }
        final budgetText = _budgetController.text.trim();
        if (budgetText.isNotEmpty && num.tryParse(budgetText) == null) {
          return 'Enter your budget as a number.';
        }
        final capText = _dailyCapController.text.trim();
        if (capText.isNotEmpty && num.tryParse(capText) == null) {
          return 'Enter the daily cap as a number.';
        }
    }
    return null;
  }

  void _handleNext() {
    final error = _validateStep(_currentStep);
    if (error != null) {
      _showMessage(error);
      return;
    }
    if (_currentStep < _stepTitles.length - 1) {
      setState(() => _currentStep++);
    }
  }

  void _handleBack() {
    if (_currentStep > 0) setState(() => _currentStep--);
  }

  Future<void> _pickDate({required bool isStart}) async {
    final now = DateTime.now();
    final initial = isStart ? (_startAt ?? now) : (_endAt ?? _startAt ?? now);
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
      helpText: isStart ? 'Select start date' : 'Select end date',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      helpText: isStart ? 'Select start time' : 'Select end time',
    );
    if (!mounted) return;
    final combined = DateTime(
      date.year,
      date.month,
      date.day,
      time?.hour ?? 0,
      time?.minute ?? 0,
    );
    setState(() {
      if (isStart) {
        _startAt = combined;
      } else {
        _endAt = combined;
      }
    });
  }

  Future<void> _pickImage() async {
    final user = widget.client.auth.currentUser;
    if (user == null) {
      _showMessage('Sign in to add an image.');
      return;
    }
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() => _uploadingImage = true);
      final path = _storage.buildPath(
        userId: user.id,
        folder: 'ads',
        name: '${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await _storage.upload(
        path: path,
        bytes: bytes,
        contentType: 'image/jpeg',
      );
      if (!mounted) return;
      setState(() {
        _imagePath = path;
        _uploadingImage = false;
      });
    } on PostgrestException catch (error) {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      _showMessage(error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      _showMessage('Could not upload the image. Please try again.');
    }
  }

  Future<void> _submit() async {
    for (final step in const [0, 1, 3]) {
      final error = _validateStep(step);
      if (error != null) {
        _showMessage(error);
        return;
      }
    }

    final title = _titleController.text.trim();
    final body = _bodyController.text.trim();
    final cta = _ctaController.text.trim();
    final budget = num.tryParse(_budgetController.text.trim()) ?? 0;
    final dailyCapText = _dailyCapController.text.trim();
    final dailyCap = dailyCapText.isEmpty ? null : num.tryParse(dailyCapText);

    setState(() => _isBusy = true);
    try {
      await _service.createCampaign(
        surface: _surface!,
        title: title,
        body: body,
        ctaLabel: cta.isEmpty ? null : cta,
        listingId: _surface == 'boost' ? _selectedProductId : null,
        imagePath: _imagePath,
        targetUniversityId: _audience == 'my' ? widget.universityId : null,
        startAt: _startAt,
        endAt: _endAt,
        budgetUgx: budget,
        dailyCapUgx: dailyCap,
        priority: _priority,
      );
      if (!mounted) return;
      _showMessage('Promotion submitted for review.');
      Navigator.of(context).pop(true);
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } on AuthException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) {
        _showMessage('Could not submit the promotion. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Create promotion'),
        backgroundColor: _navy,
        foregroundColor: Colors.white,
      ),
      body: Stepper(
        currentStep: _currentStep,
        type: StepperType.vertical,
        onStepContinue: _handleNext,
        onStepCancel: _handleBack,
        onStepTapped: (index) {
          if (index < _currentStep) setState(() => _currentStep = index);
        },
        controlsBuilder: _buildControls,
        steps: [
          for (var i = 0; i < _stepTitles.length; i++)
            Step(
              title: Text(_stepTitles[i]),
              isActive: _currentStep >= i,
              state: _currentStep > i ? StepState.complete : StepState.indexed,
              content: _buildStepContent(i),
            ),
        ],
      ),
    );
  }

  Widget _buildControls(BuildContext context, ControlsDetails details) {
    final isLast = _currentStep == _stepTitles.length - 1;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Row(
        children: [
          if (_currentStep > 0)
            TextButton(
              onPressed: _isBusy ? null : _handleBack,
              child: const Text('Back'),
            ),
          const Spacer(),
          FilledButton(
            onPressed: _isBusy ? null : (isLast ? _submit : _handleNext),
            style: FilledButton.styleFrom(backgroundColor: _orange),
            child: _isBusy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(isLast ? 'Submit for review' : 'Next'),
          ),
        ],
      ),
    );
  }

  Widget _buildStepContent(int index) {
    switch (index) {
      case 0:
        return _buildGoalStep();
      case 1:
        return _buildPlacementStep();
      case 2:
        return _buildAudienceStep();
      case 3:
        return _buildScheduleStep();
      default:
        return _buildReviewStep();
    }
  }

  Widget _sectionHint(String text) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  Widget _buildGoalStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHint(
          'Choose the outcome you want, and we\'ll suggest a placement.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in _goals.entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: _goal == entry.key,
                selectedColor: _orange.withValues(alpha: 0.18),
                onSelected: (_) => _setGoal(entry.key),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPlacementStep() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHint('Pick where your promotion should appear.'),
        const SizedBox(height: 8),
        for (final surface in _surfaces) _surfaceTile(surface, theme),
        const SizedBox(height: 20),
        TextField(
          controller: _titleController,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Title',
            hintText: 'e.g. 20% off this week',
            prefixIcon: Icon(Icons.title),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _bodyController,
          minLines: 2,
          maxLines: 4,
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Body',
            hintText: 'Tell students what the offer is',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _ctaController,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Call-to-action label',
            hintText: 'e.g. Shop now',
            prefixIcon: Icon(Icons.touch_app_outlined),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Image (optional)',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        _imageField(theme),
        if (_surface == 'boost') ...[
          const SizedBox(height: 20),
          _productPicker(theme),
        ],
      ],
    );
  }

  Widget _surfaceTile(_SurfaceOption option, ThemeData theme) {
    final selected = _surface == option.value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? _orange.withValues(alpha: 0.10)
            : theme.colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? _orange : theme.dividerColor,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _surface = option.value),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(
                  option.icon,
                  color: selected
                      ? _orange
                      : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        option.name,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: _navy,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        option.description,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: selected
                      ? _orange
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _imageField(ThemeData theme) {
    if (_imagePath != null) {
      return Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: CampyImage(
              _storage.publicUrl(_imagePath!),
              width: 72,
              height: 72,
              fit: BoxFit.cover,
              errorWidget: Container(
                width: 72,
                height: 72,
                color: _teal.withValues(alpha: 0.15),
                child: const Icon(Icons.image_outlined),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Image uploaded.', style: theme.textTheme.bodySmall),
          ),
          TextButton.icon(
            onPressed: _uploadingImage
                ? null
                : () => setState(() => _imagePath = null),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remove'),
          ),
        ],
      );
    }
    return FilledButton.tonalIcon(
      onPressed: _uploadingImage ? null : _pickImage,
      icon: _uploadingImage
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.add_photo_alternate_outlined),
      label: Text(_uploadingImage ? 'Uploading…' : 'Add image'),
    );
  }

  Widget _productPicker(ThemeData theme) {
    final hasValue = _products.any((product) => product.id == _selectedProductId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Product to sponsor',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        if (_loadingProducts)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(),
          )
        else if (_products.isEmpty)
          Text(
            'You have no products to sponsor yet. Add a listing first.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          )
        else
          InputDecorator(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.inventory_2_outlined),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                isExpanded: true,
                value: hasValue ? _selectedProductId : null,
                hint: const Text('Select a product'),
                onChanged: (value) =>
                    setState(() => _selectedProductId = value),
                items: [
                  for (final product in _products)
                    DropdownMenuItem(
                      value: product.id,
                      child: Text(
                        product.title,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildAudienceStep() {
    final theme = Theme.of(context);
    final hasCampus = widget.universityId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHint('Choose who sees this promotion.'),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(
              value: 'my',
              label: const Text('My campus'),
              icon: const Icon(Icons.school_outlined),
              enabled: hasCampus,
            ),
            const ButtonSegment(
              value: 'all',
              label: Text('All campuses'),
              icon: Icon(Icons.public),
            ),
          ],
          selected: {_audience},
          onSelectionChanged: (selection) =>
              setState(() => _audience = selection.first),
        ),
        const SizedBox(height: 12),
        Text(
          hasCampus
              ? (_audience == 'my'
                    ? 'Shown to students on your campus.'
                    : 'Shown to students across all Campy campuses.')
              : 'Your campus is not set, so this promotion will run across all campuses.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        Card(
          elevation: 0,
          color: _teal.withValues(alpha: 0.08),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Icon(Icons.info_outline, color: _teal),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Category targeting is reserved for a future update.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildScheduleStep() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHint(
          'Set when the promotion runs and how much you want to spend.',
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _dateField(
                label: 'Start',
                value: _startAt,
                onTap: () => _pickDate(isStart: true),
                theme: theme,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _dateField(
                label: 'End',
                value: _endAt,
                onTap: () => _pickDate(isStart: false),
                theme: theme,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _budgetController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Budget (UGX)',
            hintText: 'e.g. 50000',
            prefixIcon: Icon(Icons.payments_outlined),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _dailyCapController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Daily cap (UGX, optional)',
            hintText: 'e.g. 10000',
            prefixIcon: Icon(Icons.timelapse_outlined),
          ),
        ),
      ],
    );
  }

  Widget _dateField({
    required String label,
    required DateTime? value,
    required VoidCallback onTap,
    required ThemeData theme,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event_outlined),
        ),
        child: Text(
          value == null ? 'Select date' : _formatDateTime(value),
          style: theme.textTheme.bodyLarge?.copyWith(
            color: value == null ? theme.colorScheme.onSurfaceVariant : null,
          ),
        ),
      ),
    );
  }

  Widget _buildReviewStep() {
    final theme = Theme.of(context);
    final surfaceName = _surface == null
        ? '—'
        : _surfaces
              .firstWhere((surface) => surface.value == _surface)
              .name;
    String? productTitle;
    for (final product in _products) {
      if (product.id == _selectedProductId) {
        productTitle = product.title;
        break;
      }
    }
    final budgetText = _budgetController.text.trim();
    final capText = _dailyCapController.text.trim();

    return Card(
      elevation: 0,
      color: _teal.withValues(alpha: 0.06),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _reviewRow(
              'Goal',
              _goal == null ? '—' : _goals[_goal]!,
              theme,
            ),
            _reviewRow('Placement', surfaceName, theme),
            if (productTitle != null)
              _reviewRow('Product', productTitle, theme),
            _reviewRow(
              'Title',
              _titleController.text.trim().isEmpty
                  ? '—'
                  : _titleController.text.trim(),
              theme,
            ),
            _reviewRow(
              'CTA',
              _ctaController.text.trim().isEmpty
                  ? '—'
                  : _ctaController.text.trim(),
              theme,
            ),
            _reviewRow(
              'Audience',
              _audience == 'my' ? 'My campus' : 'All campuses',
              theme,
            ),
            _reviewRow(
              'Schedule',
              '${_startAt == null ? '—' : _formatDateTime(_startAt!)} → '
                  '${_endAt == null ? '—' : _formatDateTime(_endAt!)}',
              theme,
            ),
            _reviewRow(
              'Budget',
              'UGX ${budgetText.isEmpty ? '0' : budgetText}',
              theme,
            ),
            if (capText.isNotEmpty)
              _reviewRow('Daily cap', 'UGX $capText', theme),
            _reviewRow('Image', _imagePath == null ? 'None' : 'Added', theme),
          ],
        ),
      ),
    );
  }

  Widget _reviewRow(String label, String value, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: _navy,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
