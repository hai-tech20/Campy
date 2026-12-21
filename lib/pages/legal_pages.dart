import 'package:flutter/material.dart';

/// Renders a legal document made of titled sections.
class _LegalSection {
  const _LegalSection(this.title, this.body);
  final String title;
  final List<String> body;
}

const String _updated = 'Last updated: 14 December 2026';
const String _contactEmail = 'skybuildtechnologies@gmail.com';

const List<_LegalSection> _termsSections = [
  _LegalSection('1. Who we are', [
    'Campy is a campus marketplace operated and sponsored by SkyBuild Technologies '
        '(skybuildtechnologies.com), the business name used by Haitham Igulu, a sole '
        'proprietor based in Kampala, Uganda.',
    'By creating an account or using Campy you agree to these Terms. If you do not '
        'agree, do not use the app.',
  ]),
  _LegalSection('2. Eligibility and accounts', [
    'You must provide accurate registration details (including a valid email, phone '
        'number, date of birth and course) and keep them up to date. You are responsible '
        'for keeping your login credentials secure and for all activity under your account.',
    'You may not share, sell or transfer your account. We may suspend or close accounts '
        'that breach these Terms.',
  ]),
  _LegalSection('3. Student and vendor accounts', [
    'Campy offers a Student account and a Vendor account. Student accounts are flexible: '
        'students can buy, sell, post requests, offer tutoring and use all standard features.',
    'Vendor accounts are intended for campus businesses and shops and are covered by a '
        'separate vendor package and its additional terms. You must choose a Student or '
        'Vendor account type to continue using Campy.',
  ]),
  _LegalSection('4. Listings and acceptable use', [
    'You are responsible for everything you post. Listings must be lawful, accurate and '
        'yours to offer. You must not post stolen, counterfeit or illegal items; weapons, '
        'drugs, alcohol, tobacco, prescription medicines or live animals; adult, hateful, '
        'harassing or defamatory material; scams, spam or misleading offers; or content that '
        'infringes anyone\u2019s intellectual property or privacy.',
    'Do not misuse the app, attempt to break its security, scrape data, or interfere with '
        'other members.',
  ]),
  _LegalSection('5. Transactions between members', [
    'Campy connects buyers and sellers but is not a party to the underlying sale and does '
        'not guarantee an item’s quality, safety or delivery. Campy wallet deposits and '
        'mobile-money payments are processed through Nylon Pay. All prices are shown in '
        'Ugandan shillings (UGX).',
    'Campy charges a 3.5% service fee, added on top of the requested amount, when a member '
        'sends wallet funds to another member or withdraws wallet funds to mobile money. '
        'The app shows the fee and total amount to be deducted before confirmation; the fee '
        'is rounded to the nearest whole UGX. The fee '
        'does not apply to wallet deposits, purchases, product advertising charges, or '
        'fee-free transfers and payouts made by Campy administrators. Provider fees, if any, '
        'are separate. Check the recipient, amount and mobile-money details before confirming.',
  ]),
  _LegalSection('6. Meetup locations and safety', [
    'Meetup locations are community-built and may be inaccurate or change. Meet in safe, '
        'public places, ideally during the day, and share no more personal information than '
        'necessary. You use meetup suggestions and attend any meeting at your own risk.',
  ]),
  _LegalSection('7. Tutors and course notifications', [
    'Tutors list themselves under the Tutoring category and provide the course they teach. '
        'Members studying the same course may receive a notification when a tutor posts. '
        'Course-based matches are informational only and Campy does not verify the '
        'qualifications of any tutor. Check credentials yourself before engaging anyone.',
  ]),
  _LegalSection('8. Content and intellectual property', [
    'You keep ownership of the content you post and grant Campy a licence to host, display '
        'and share it within the app so the service can work. Campy\u2019s own name, design, '
        'code and branding belong to SkyBuild Technologies and may not be copied without '
        'permission.',
  ]),
  _LegalSection('9. Moderation, suspension and termination', [
    'We may review, hide, edit or remove content, and suspend or terminate accounts, if we '
        'believe these Terms are breached or the service is being misused.',
  ]),
  _LegalSection('10. Disclaimers', [
    'Campy is provided "as is" and "as available". We do not guarantee uninterrupted, '
        'error-free or secure operation, and we do not guarantee the quality, safety or '
        'legality of anything listed.',
  ]),
  _LegalSection('11. Limitation of liability', [
    'To the maximum extent permitted by law, SkyBuild Technologies is not liable for any '
        'indirect, incidental, consequential, special or punitive damages, or for loss of '
        'business, data or goodwill, arising from your use of Campy. Our total liability is '
        'limited to the amount you paid us for the relevant service, if any.',
  ]),
  _LegalSection('12. Changes to these Terms', [
    'We may update these Terms from time to time to reflect changes in the service or the '
        'law. Material changes take effect when published in the app. Continuing to use '
        'Campy after that means you accept the updated Terms.',
  ]),
  _LegalSection('13. Governing law', [
    'These Terms are governed by the laws of the Republic of Uganda. Disputes are subject '
        'to the exclusive jurisdiction of the courts located in Kampala, Uganda, unless '
        'mandatory law requires otherwise.',
  ]),
  _LegalSection('14. Contact', [
    'Questions about these Terms: $_contactEmail.',
  ]),
];

const List<_LegalSection> _privacySections = [
  _LegalSection('1. Who we are', [
    'Campy is operated and sponsored by SkyBuild Technologies '
        '(skybuildtechnologies.com), the business name used by Haitham Igulu, a sole '
        'proprietor based in Kampala, Uganda. This policy explains what we collect through '
        'Campy, why we collect it, and how it is handled.',
  ]),
  _LegalSection('2. Information we collect', [
    'Account details: your name, email address, phone number, date of birth, course, '
        'university, account type (student or vendor), and optional photo.',
    'Listing and request content: titles, descriptions, prices, photos, and the meetup '
        'location (place, position and note) you attach to a post.',
    'Messages: the content of chats with other members inside Campy.',
    'Usage and device data: basic technical and diagnostic data needed to run and secure '
        'the app.',
  ]),
  _LegalSection('3. How we use your information', [
    'We use your information to create and secure your account, show nearby listings and '
        'course-based tutor notifications, deliver messages, moderate content, prevent abuse '
        'and fraud, provide support, and meet legal obligations. We do not sell your '
        'personal information.',
  ]),
  _LegalSection('4. Course-based notifications', [
    'If you add a course you may be notified when a tutor lists that same course. Your '
        'course is used only for these matches and is not shown publicly beyond what you '
        'choose to share on your own listings.',
  ]),
  _LegalSection('5. Legal bases', [
    'Where required by law we rely on your consent; otherwise we process information to '
        'perform our contract with you, to comply with legal obligations, and for our '
        'legitimate interests in running and protecting Campy.',
  ]),
  _LegalSection('6. Service providers and sharing', [
    'We share information only with providers that help us run Campy: Supabase for '
        'database, authentication and file storage; Google when you choose to sign in with '
        'Google; our email-delivery provider to send verification and password-reset '
        'messages; and authorities where we are legally required to do so. These providers '
        'process data under their own terms and privacy notices.',
  ]),
  _LegalSection('7. Cookies and local storage', [
    'We use local storage on your device (for example, to cache university place '
        'suggestions and keep you signed in). We do not use advertising or third-party '
        'tracking cookies inside the app.',
  ]),
  _LegalSection('8. Data retention', [
    'We keep your information for as long as your account is active and for as long as '
        'reasonably needed to resolve disputes and meet record-keeping obligations. You can '
        'ask us to delete your account and personal data.',
  ]),
  _LegalSection('9. Security', [
    'We use reasonable technical and organisational measures to protect your data. No '
        'system is completely secure, and information sent over public networks can carry '
        'risk, so please keep your credentials private.',
  ]),
  _LegalSection('10. Your rights', [
    'You can ask what information we hold about you, request a correction, or ask us to '
        'delete it, subject to records we are required to keep.',
  ]),
  _LegalSection('11. Children', [
    'Campy is for university students and is not intended for children below the minimum '
        'age required to use the service in your country.',
  ]),
  _LegalSection('12. Changes to this policy', [
    'We may update this policy from time to time. Material changes take effect when '
        'published in the app.',
  ]),
  _LegalSection('13. Contact', [
    'Privacy questions or requests: $_contactEmail.',
  ]),
];

class _LegalScaffold extends StatelessWidget {
  const _LegalScaffold({required this.title, required this.sections});

  final String title;
  final List<_LegalSection> sections;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Text(
            title,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _updated,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          for (final section in sections) ...[
            Text(
              section.title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            for (final paragraph in section.body) ...[
              Text(paragraph, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class TermsOfServicePage extends StatelessWidget {
  const TermsOfServicePage({super.key});

  @override
  Widget build(BuildContext context) =>
      const _LegalScaffold(title: 'Terms of Service', sections: _termsSections);
}

class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const _LegalScaffold(title: 'Privacy Policy', sections: _privacySections);
}
