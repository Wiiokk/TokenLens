[← Token Lens](../README.fr.md) · [简体中文](guide.zh-CN.md) · [English](guide.en.md) · [한국어](guide.ko.md) · [日本語](guide.ja.md) · [Español](guide.es.md) · **Français** · [Deutsch](guide.de.md) · [Português (Brasil)](guide.pt-BR.md)

# Guide de Token Lens

## Installer et choisir la langue

Sur un Mac avec puce Apple sous macOS 26 ou ultérieur, téléchargez l’archive se terminant par `macOS-arm64.zip` depuis la [page des versions](https://github.com/Wiiokk/TokenLens/releases/latest). Vérifiez la provenance du fichier. L’application est signée localement et n’est pas notariée par Apple. Décompressez l’archive et déplacez `Token Lens.app` dans Applications.

À partir de la version interne 66, huit langues sont disponibles. Dans **Réglages → Général → Langue**, choisissez **Français** ou **Système**, puis relancez l’application.

## Connecter les sources

Activez les clients dans **Réglages → Sources de données**. Vérifiez les dossiers et le nombre de fichiers dans la barre latérale. La lecture des journaux compressés nécessite `zstd`.

| Client | Données disponibles |
| --- | --- |
| ChatGPT / Codex | Sessions et archives de `~/.codex` ou `$CODEX_HOME`. Les relevés locaux proviennent de Codex. |
| Claude | Journaux Claude Code et tâches Cowork. Connectez claude.ai pour consulter le quota. La synchronisation des discussions est facultative et désactivée par défaut. |
| Antigravity | Journaux sous `~/.gemini`. Avec le dossier par défaut et un compte Google connecté, la CLI 1.5.22 ou ultérieure fournit les quotas. |
| DeepSeek | Sessions Harness dans `~/.dsh/sessions` ou `$DSH_HOME/sessions`. Seule la consultation du solde nécessite une clé API, conservée dans le trousseau macOS. |

## Changer de compte et lire le quota

Changez de compte dans Codex. Si les contrôles automatiques sont actifs, Token Lens masque l’ancien relevé pendant la vérification. En cas d’échec, cliquez sur **Actualiser**. Cliquez sur le nom près du quota pour comparer les derniers relevés des comptes. Le crayon permet de choisir un surnom et une couleur sur ce Mac.

Un quota partagé déclaré apparaît une seule fois. Si seul Codex apparaît et que ChatGPT confirme le partage, activez **Considérer le quota comme partagé entre ChatGPT et Codex** pour ce compte. Les quotas déclarés séparément restent distincts.

**≈** indique une estimation locale. Si les requêtes locales n’expliquent pas la baisse mesurée, Token Lens affiche le relevé, exclut cet intervalle de l’étalonnage et attend de nouvelles données fiables. Il ne peut pas départager les discussions et les autres appareils.

## Raccourcis

| Touches | Action |
| --- | --- |
| ⌘1 / ⌘2 / ⌘3 | Tableau de bord, flux des requêtes, tendances |
| ⌘0 / ⌘⇧E | Flux d’usage, exécution |
| ⌘⇧M / ⌘R | Afficher ou masquer le panneau, actualiser |
| ← / → / Échap | Parcourir les valeurs épinglées, détacher |

## Confidentialité et mises à jour

Le registre reste sur ce Mac. Vérifiez les titres, noms et montants avant de partager un export. Les prix API équivalents restent distincts de l’abonnement.

Dans le menu Token Lens, choisissez **Rechercher des mises à jour…**. Après le téléchargement, laissez la vérification du paquet et de sa signature se terminer. Si elle échoue, téléchargez à nouveau la version officielle.
