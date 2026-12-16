<p align="center">
  <img src="docs/images/banner.png" width="1100" alt="Token Lens">
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <a href="./README.en.md">English</a> · <a href="./README.ko.md">한국어</a> · <a href="./README.ja.md">日本語</a> · <a href="./README.es.md">Español</a> · <strong>Français</strong> · <a href="./README.de.md">Deutsch</a> · <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <strong>Suivez votre consommation d’IA, vos quotas restants et le coût équivalent aux tarifs de l’API sur votre Mac.</strong><br>
  Codex · Claude · Antigravity · DeepSeek
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>↓ Télécharger pour Mac</strong></a> · <a href="./docs/guide.fr.md">Guide d’utilisation</a> · <a href="./CHANGELOG.md">Historique des versions</a> · <a href="./SUPPORT.md">Soutenir le projet</a><br>
  <sub>macOS 26+ · Apple silicon · SwiftUI · Liquid Glass</sub>
</p>

<p align="center">
  <strong>Version publiée</strong> <a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.24.0">v0.24.0 (65)</a> 简体中文 · English · 한국어<br>
  <strong>Code en développement</strong> <a href="./CHANGELOG.md">main (66)</a> 8 langues · Comptes multiples et quotas partagés
</p>

## La consommation en un coup d’œil

<table>
<tr>
<td width="40%" align="center" valign="middle">
  <a href="./docs/images/menu-fr-light.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/menu-fr-dark.png">
    <img src="./docs/images/menu-fr-light.png" width="320" alt="Token Lens · Barre des menus · Données de démonstration">
  </picture></a>
  <br><sub>Barre des menus · Données de démonstration</sub>
</td>
<td width="60%" valign="middle">
  <p><strong>Vos quotas en un coup d’œil</strong><br>La barre des menus affiche votre consommation récente et le rythme auquel vous utilisez votre quota. Dès que les données suffisent, elle indique aussi quand vous risquez d’atteindre la limite.</p>
  <p><strong>Retrouvez le détail de chaque requête</strong><br>Pour chaque projet, consultez le modèle utilisé, les lectures et écritures en cache et les données de sortie. Estimez le coût avec un autre modèle.</p>
  <p><strong>Identifiez chaque compte et son quota</strong><br>Depuis le build 66, Token Lens reconnaît les comptes Codex et vous permet de signaler les quotas partagés. Les surnoms et les couleurs restent sur votre Mac.</p>
</td>
</tr>
</table>

[↗ Tableau de bord en anglais](./docs/images/overview-en.png)

## Premiers pas

Sur un Mac avec puce Apple sous macOS 26 ou ultérieur, téléchargez l’archive se terminant par `macOS-arm64.zip` depuis la [page des versions](https://github.com/Wiiokk/TokenLens/releases/latest). Vérifiez la provenance du fichier. L’application est signée localement et n’est pas notariée par Apple. Décompressez l’archive et déplacez `Token Lens.app` dans Applications.

La lecture des journaux locaux ne nécessite aucune clé d’API. La vérification automatique du quota Codex et la mise à jour des taux de change sont activées par défaut. Vous pouvez les désactiver dans Réglages. Le signe ≈ indique une estimation. Consultez votre facture pour connaître le montant réel.

[**Guide d’utilisation →**](./docs/guide.fr.md)

## Clients compatibles

Activez les clients dans **Réglages → Sources de données**. Vérifiez les dossiers et le nombre de fichiers dans la barre latérale. La lecture des journaux compressés nécessite `zstd`.

| Client | Données disponibles |
| --- | --- |
| <img src="Sources/TokenLens/ProviderMarks/chatgpt.png" width="18" height="18" alt=""> **ChatGPT / Codex** | Sessions et archives de `~/.codex` ou `$CODEX_HOME`. Les relevés locaux proviennent de Codex. |
| <img src="Sources/TokenLens/ProviderMarks/claude.png" width="18" height="18" alt=""> **Claude** | Journaux Claude Code et tâches Cowork. Connectez claude.ai pour consulter le quota. La synchronisation des discussions est facultative et désactivée par défaut. |
| <img src="Sources/TokenLens/ProviderMarks/antigravity.png" width="18" height="18" alt=""> **Antigravity** | Journaux sous `~/.gemini`. Avec le dossier par défaut et un compte Google connecté, la CLI 1.5.22 ou ultérieure fournit les quotas. |
| <img src="Sources/TokenLens/ProviderMarks/deepseek.png" width="18" height="18" alt=""> **DeepSeek** | Sessions Harness dans `~/.dsh/sessions` ou `$DSH_HOME/sessions`. Seule la consultation du solde nécessite une clé API, conservée dans le trousseau macOS. |

---

[Signaler un problème](https://github.com/Wiiokk/TokenLens/issues/new?template=01-bug.yml) · [Proposer une fonctionnalité](https://github.com/Wiiokk/TokenLens/issues/new?template=02-feature.yml) · [Signaler un problème de sécurité en privé](https://github.com/Wiiokk/TokenLens/security/advisories/new) · [Conditions de licence](./LICENSE)
