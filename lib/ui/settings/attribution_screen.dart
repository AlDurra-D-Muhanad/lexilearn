import 'package:flutter/material.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';

/// The chrome, in Arabic.
const String _title = 'المصادر والتراخيص';

/// The opening statement: where translation runs and what leaves the device.
const String _intro =
    'يعمل محرك الترجمة داخل التطبيق على جهازك، دون إرسال النصوص إلى أي خادم.';

const String _motorHeading = 'محرك الترجمة';
const String _motorName = 'Bergamot Translator';
const String _motorPackage = '@browsermt/bergamot-translator';
const String _motorVersion = '0.4.9';
const String _motorLicense = 'MPL-2.0';
const String _motorUrl = 'https://github.com/browsermt/bergamot-translator';
const String _motorNote = 'يعتمد المحرك على Marian NMT، ويُستخدم وفق ترخيص MIT.';

const String _modelsHeading = 'نماذج الترجمة';
const String _modelsName = 'نماذج Firefox Translations من مؤسسة Mozilla';
const String _modelsFile = 'models.json';
const String _modelsDate = '2026-12-13';
const String _modelsLicense = 'CC-BY 4.0';
const String _modelsModelsUrl =
    'https://github.com/mozilla/firefox-translations-models';
const String _modelsProjectUrl =
    'https://github.com/mozilla/firefox-translations';
const String _modelsLicenseNote = 'تُستخدم النماذج وفق ترخيص CC-BY 4.0';
const String _modelsDownloadNote =
    'عند اختيارك لغة، تُنزَّل النماذج من مساحة التخزين العامة لمؤسسة Mozilla.';

const String _textsHeading = 'النصوص';
const String _textsBody =
    'لا يجمع التطبيق أي بيانات ولا يرسل أي نصوص أو إحصاءات استخدام.';

const String _packageLabel = 'الحزمة';
const String _versionLabel = 'الإصدار';
const String _licenseLabel = 'الترخيص';
const String _linkLabel = 'الرابط';
const String _modelsFileLabel = 'بيانات النماذج';
const String _modelsDateLabel = 'إصدار البيانات';
const String _modelsRepoLabel = 'مستودع النماذج';
const String _modelsProjectLabel = 'مشروع Firefox Translations';

/// The sources and licences of everything the translation engine relies on.
///
/// **A static reference page, not a licence read out of a database.** The
/// dictionary this screen used to describe is gone; what ships now is an
/// on-device translation engine and the language models the user chooses to
/// download. Their names, versions, licences and links are facts about the
/// build, so they live here as constants next to the screen that shows them —
/// no controller, no `meta` table, no loading or error state, and no provider
/// beyond the app's own theme.
///
/// **The page reads top to bottom as a chain of custody for the text:**
///
/// 1. Where translation runs — the intro card, on the device.
/// 2. The engine that runs it — Bergamot Translator, its package, version,
///    licence and repository, plus the Marian NMT engine beneath it.
/// 3. The models it runs on — Mozilla's Firefox Translations models, their
///    `models.json` manifest (2026-12-13), their licence and repositories, and
///    the note that a model is downloaded only when the user picks its language.
/// 4. What never leaves the device — the texts card, last.
///
/// Every section is an [AppSurface] card under a heading, as on Settings, and
/// every colour comes from [AppColors] so both modes stay on the brand palette.
class AttributionScreen extends StatelessWidget {
  const AttributionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        // On the background, like every other screen in the app.
        backgroundColor:
            isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
        surfaceTintColor: Colors.transparent,
        title: const Text(_title),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.m),
          children: <Widget>[
            _IntroCard(isDark: isDark),
            const SizedBox(height: AppSpacing.l),
            _SectionHeading(_motorHeading),
            const SizedBox(height: AppSpacing.s),
            _SourceCard(
              cardKey: const ValueKey<String>('attribution-motor-card'),
              icon: Icons.memory_rounded,
              title: _motorName,
              latinTitle: true,
              facts: const <_Fact>[
                _Fact(_packageLabel, _motorPackage),
                _Fact(_versionLabel, _motorVersion),
                _Fact(_licenseLabel, _motorLicense),
                _Fact(_linkLabel, _motorUrl),
              ],
              notes: const <String>[_motorNote],
            ),
            const SizedBox(height: AppSpacing.l),
            _SectionHeading(_modelsHeading),
            const SizedBox(height: AppSpacing.s),
            _SourceCard(
              cardKey: const ValueKey<String>('attribution-models-card'),
              icon: Icons.cloud_download_outlined,
              title: _modelsName,
              facts: const <_Fact>[
                _Fact(_modelsFileLabel, _modelsFile),
                _Fact(_modelsDateLabel, _modelsDate),
                _Fact(_licenseLabel, _modelsLicense),
                _Fact(_modelsRepoLabel, _modelsModelsUrl),
                _Fact(_modelsProjectLabel, _modelsProjectUrl),
              ],
              notes: const <String>[
                _modelsLicenseNote,
                _modelsDownloadNote,
              ],
            ),
            const SizedBox(height: AppSpacing.l),
            _SectionHeading(_textsHeading),
            const SizedBox(height: AppSpacing.s),
            _TextsCard(
              cardKey: const ValueKey<String>('attribution-texts-card'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The opening card: a shield tile and the sentence that says translation runs
/// on the device and no text is sent to a server.
class _IntroCard extends StatelessWidget {
  const _IntroCard({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppSurface(
      padding: const EdgeInsets.all(AppSpacing.m),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _IconTile(icon: Icons.lock_outline_rounded, isDark: isDark),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                _intro,
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A section heading above its card, as Settings draws them.
class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Text(
      text,
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    );
  }
}

/// One fact in a [_SourceCard]: a muted Arabic label above its Latin value.
@immutable
class _Fact {
  const _Fact(this.label, this.value);

  final String label;
  final String value;
}

/// A source card: an icon tile and title, the facts separated by hairlines, and
/// the notes that qualify them.
///
/// **The values are Latin runs** — package names, versions, licence identifiers,
/// URLs — so each is set in [AppText.latin], carries `TextDirection.ltr`, and is
/// right-aligned inside the RTL card. A long URL wraps over as many lines as it
/// needs instead of being clipped or ellipsized: a licence link that cannot be
/// read is not a licence link.
class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.cardKey,
    required this.icon,
    required this.title,
    required this.facts,
    required this.notes,
    this.latinTitle = false,
  });

  /// Key placed on the card's [AppSurface], so a test can reach the surface
  /// itself rather than a private wrapper.
  final Key cardKey;
  final IconData icon;
  final String title;
  final List<_Fact> facts;
  final List<String> notes;

  /// Whether [title] is a pure Latin run (`Bergamot Translator`).
  final bool latinTitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final hairline = isDark ? AppColors.borderDark : AppColors.borderLight;
    final ink = isDark ? AppColors.textDark : AppColors.textLight;

    return AppSurface(
      key: cardKey,
      padding: const EdgeInsets.all(AppSpacing.m),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _IconTile(icon: icon, isDark: isDark),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Text(
                    title,
                    textDirection: latinTitle ? TextDirection.ltr : null,
                    textAlign: latinTitle ? TextAlign.left : null,
                    style: latinTitle
                        ? AppText.latinDisplay.copyWith(
                            color: AppColors.accentInk(isDark),
                            fontSize: 18,
                            height: 1.3,
                          )
                        : theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700, height: 1.4),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          for (var i = 0; i < facts.length; i++) ...<Widget>[
            if (i > 0) Divider(height: 1, thickness: 1, color: hairline),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    facts[i].label,
                    style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    facts[i].value,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    style: AppText.latin.copyWith(
                      color: ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (notes.isNotEmpty) ...<Widget>[
            Divider(height: 1, thickness: 1, color: hairline),
            const SizedBox(height: AppSpacing.s),
            for (var i = 0; i < notes.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: AppSpacing.xs),
              Text(
                notes[i],
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: secondary, height: 1.5),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// The closing card under «النصوص»: what the app does not collect.
class _TextsCard extends StatelessWidget {
  const _TextsCard({required this.cardKey});

  final Key cardKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return AppSurface(
      key: cardKey,
      padding: const EdgeInsets.all(AppSpacing.m),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _IconTile(icon: Icons.privacy_tip_outlined, isDark: isDark),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                _textsBody,
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The 44-point icon tile the cards open with.
///
/// **The accent ink, not raw gold in light mode**: the tile is the gold field
/// over dark card surfaces and the light page background in light mode, so the
/// same rule the privacy card follows applies — [AppColors.accentInk] carries
/// the gold in dark mode and the body ink in light mode.
class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon, required this.isDark});

  final IconData icon;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: isDark ? AppColors.goldField : AppColors.backgroundLight,
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Icon(icon, color: AppColors.accentInk(isDark)),
    );
  }
}
