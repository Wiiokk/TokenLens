[← Token Lens](../README.fr.md) · [English](guide.en.md) · [简体中文](guide.zh-CN.md) · [한국어](guide.ko.md) · [日本語](guide.ja.md) · [Español](guide.es.md) · **Français** · [Deutsch](guide.de.md) · [Português (Brasil)](guide.pt-BR.md)

# Guide de Token Lens

## Installer et choisir la langue

Sur un Mac avec puce Apple sous macOS 26 ou ultérieur, téléchargez l’archive se terminant par `macOS-arm64.zip` depuis la [page des versions](https://github.com/Wiiokk/TokenLens/releases/latest). Vérifiez la provenance du fichier. L’application est signée localement et n’est pas notariée par Apple. Décompressez l’archive et déplacez `Token Lens.app` dans Applications.

Huit langues sont disponibles. Dans **Réglages → Général → Langue**, choisissez **Français** ou **Système**, puis relancez l’application.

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

## Rythme de consommation et économies d’énergie

En mode normal comme en mode Boost, le petit graphique du tableau de bord actualise les barres, la direction et le balayage lumineux toutes les 30 secondes. Le balayage ne se répète que si le relevé ou la période change. En mode Boost, la valeur du quota reste en temps réel. Pour un quota unique, les tendances à court et à long terme alternent toutes les 60 secondes dès que les deux sont disponibles.

Si les données et la place le permettent, le graphique indique la variation relative du rythme de consommation. **+25 %** signifie que la consommation moyenne par minute a augmenté d’un quart entre la première et la seconde moitié de la période.

Lorsque vous changez rapidement de page, Token Lens réutilise les tableaux et suspend les animations masquées. L’app regroupe les analyses coûteuses quand la fenêtre principale est masquée. Le HUD et son halo se mettent en pause quand l’écran se verrouille ou s’éteint.

## Raccourcis

| Touches | Action |
| --- | --- |
| ⌘1 / ⌘2 / ⌘3 | Tableau de bord, flux des requêtes, tendances |
| ⌘4 / ⌘5 / ⌘6 | Modèle, projet, session |
| ⌘7 / ⌘8 | Heures actives, sources de données |
| ⌘9 / ⌘⇧E | Flux d’usage, exécution |
| ⌘⇧A | Agents |
| ⌘⇧M / ⌘R | Afficher ou masquer le panneau, actualiser |
| ← / → / Échap | Parcourir les valeurs épinglées, détacher |
<a id="desktop"></a>
## Barre flottante, sessions et Ling

Choisissez la position de la barre flottante dans les réglages. Survolez l’encoche ou la capsule pour ouvrir le panneau. Cliquez pour changer de fournisseur. Réglez l’éclairage au travail et au repos, la durée des alertes et le maintien des questions et demandes d’autorisation.

La courbe montre la dernière minute. Boost compte la consommation depuis son activation. Dans Session → Chronologie, cliquez sur une barre pour voir les appels du tour. Les pointillés indiquent les compressions du contexte signalées par le client.

Les réglages d’apparence permettent de choisir Liquid Glass, la transparence et le quadrillage. Ouvrez Ling dans la barre latérale pour lui offrir une friandise ou démarrer un minuteur de concentration. Ses réglages incluent les rappels et les économies d’énergie.

Archiver une session change son classement. Pour enregistrer le texte intégral chiffré sur le Mac, activez cette option dans Général. Les entrées et sorties des outils se règlent séparément. Vérifiez les exports avant de les partager.

[▶ 06:19 · English](watch.en.md)

## Confidentialité et mises à jour

Le registre reste sur ce Mac. Vérifiez les titres, noms et montants avant de partager un export. Les prix API équivalents restent distincts de l’abonnement.

Dans le menu Token Lens, choisissez **Rechercher des mises à jour…**. Après le téléchargement, laissez la vérification du paquet et de sa signature se terminer. Si elle échoue, téléchargez à nouveau la version officielle.
