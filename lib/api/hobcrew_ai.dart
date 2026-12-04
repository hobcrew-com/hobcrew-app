import 'models.dart';

enum HobcrewAiTier {
  fast('hobcrew-rychly', 'Rychlý', 'Fast'),
  balanced('hobcrew-vyvazeny', 'Vyvážený', 'Balanced'),
  smart('hobcrew-nejchytrejsi', 'Nejchytřejší', 'Smartest');

  const HobcrewAiTier(this.slug, this.cs, this.en);

  final String slug;
  final String cs;
  final String en;

  String label(String language) => language == 'cs' ? cs : en;

  static HobcrewAiTier? forProvider(String? provider) {
    final slug = provider?.replaceFirst(RegExp(r'^custom:'), '');
    return values.where((tier) => tier.slug == slug).firstOrNull;
  }

  static bool isAvailable(List<ModelProvider> providers) => providers.any(
    (provider) => provider.authenticated && forProvider(provider.slug) != null,
  );

  ModelChoice? choice(List<ModelProvider> providers) {
    final provider = providers
        .where(
          (provider) =>
              provider.authenticated && forProvider(provider.slug) == this,
        )
        .firstOrNull;
    if (provider == null || provider.models.length != 1) return null;
    return ModelChoice(provider: provider.slug, model: provider.models.single);
  }
}
