<p align="center">
  <a href="./README.md">English</a> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a> &nbsp;·&nbsp; <a href="./README.ko.md">한국어</a> &nbsp;·&nbsp; <a href="./README.ja.md">日本語</a> &nbsp;·&nbsp; <a href="./README.es.md">Español</a> &nbsp;·&nbsp; <strong>Français</strong> &nbsp;·&nbsp; <a href="./README.de.md">Deutsch</a> &nbsp;·&nbsp; <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><img src="./docs/images/0.25/cover-fr.jpg" width="1080" alt="Token Lens · Où sont passés vos tokens ce mois-ci ?"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip">↓ Télécharger pour Mac</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4">▶ Télécharger la bande-annonce · 1:00</a>
  &nbsp; · &nbsp; <a href="./docs/guide.fr.md">Guide d’utilisation</a>
  &nbsp; · &nbsp; <a href="./CHANGELOG.md">Nouveautés</a>
  <br><sub><a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0">v0.25.0 (83)</a> &nbsp; / &nbsp; macOS 26+ &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; SwiftUI + AppKit</sub>
</p>

# Où sont passés vos tokens ce mois-ci ?

Token Lens lit les relevés d’utilisation que vos outils d’IA enregistrent sur votre Mac. Comparez **Codex, Claude, Antigravity et DeepSeek**, repérez une journée de forte consommation et remontez du projet à la requête à l’origine du pic.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><img src="./docs/images/0.25/dashboard-operating-en.gif" width="992" alt="Tableau de bord de Token Lens avec deux quotas, la consommation cumulée et le détail du cache"></a>
  <br><sub>Interface native de macOS · Données de démonstration dans les captures et les vidéos</sub>
</p>

<details>
<summary>Agrandir le tableau de bord</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-fr-dark.png">
    <img src="./docs/images/0.25/dashboard-fr-light.png" width="1080" alt="Tableau de bord de Token Lens avec deux quotas, la consommation cumulée et le détail du cache">
  </picture>
</p>

</details>

### Démonstration sur Mac · anglais

[**01:00** · Télécharger la bande-annonce](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4) &nbsp; / &nbsp; [**03:12** · Visite guidée](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4) &nbsp; / &nbsp; [**06:19** · Démonstration complète](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4)

[**Chapitres**](./docs/watch.en.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p.mp4)

## Un coup d’œil sans quitter votre éditeur

<table>
<tr>
<td width="43%" valign="middle" align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><img src="./docs/images/0.25/hud-en.gif" width="400" alt="Ouverture de la barre, changement de fournisseur et réception d’une réponse"></a>
</td>
<td width="57%" valign="middle">
  <p><strong>Mon quota tiendra-t-il jusqu’à la réinitialisation ?</strong><br>Survolez l’encoche ou la capsule en haut de l’écran. Cliquez sur un fournisseur pour consulter le quota restant, l’heure de réinitialisation et, si l’historique est suffisant, une prévision.</p>
  <p><strong>Combien cette tâche a-t-elle consommé ?</strong><br>Activez <strong>Boost</strong> et choisissez un projet. Le compteur additionne les nouvelles requêtes. La courbe de la dernière minute montre à quel moment elles sont arrivées.</p>
  <p><strong>Dois-je répondre à l’agent ?</strong><br>La barre distingue les réponses, les questions et les demandes d’autorisation. Par défaut, les questions et les demandes restent visibles. Ling peut aussi vous tenir compagnie sur le bureau.</p>
</td>
</tr>
</table>

## Comprendre le coût d’une session

Ouvrez **Session → Chronologie**, puis cliquez sur une barre. Comparez les nouvelles entrées, le raisonnement, les sorties et les lectures du cache avec le graphique du contexte juste en dessous. Sans identifiant de tour, chaque requête apparaît séparément. **Exécution** situe les appels d’outils et les réponses du modèle sur un même axe temporel.

<details>
<summary><strong>Voir la chronologie d’une session de démonstration</strong></summary>

![Voir la chronologie d’une session de démonstration](./docs/images/0.25/sessions-en.png)

Classer une session et conserver l’intégralité de sa conversation sont deux réglages distincts. L’enregistrement local chiffré est facultatif. Un autre réglage permet de conserver les entrées et les sorties des outils.

</details>

## Démarrer en trois étapes

1. Téléchargez et décompressez le ZIP, puis placez **Token Lens.app** dans Applications. L’app est signée localement et n’a pas été notariée par Apple. Si elle est déjà installée, choisissez **Rechercher des mises à jour** dans l’app.
2. Ouvrez **Sources de données** et vérifiez que les relevés du dossier du client sont lisibles. Le comptage local fonctionne sans clé d’API.
3. Sélectionnez un fournisseur et une période. Appuyez sur **⌘2** pour examiner une requête. Gardez la langue du système ou choisissez l’une des huit langues dans **Réglages → Général**.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [Guide d’utilisation](./docs/guide.fr.md)

## Clients compatibles

| Clients compatibles | Informations disponibles |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Sessions Codex actives et archivées, historique des quotas par compte et limites partagées si le fournisseur les indique. Les seuls relevés locaux de Codex ne permettent pas de mesurer l’utilisation du chat web. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Utilisation de Claude Code et de Cowork, limites communiquées et synchronisation facultative des conversations claude.ai. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | Étapes avec données de consommation sur ordinateur, dans l’IDE et en ligne de commande. Une CLI compatible connectée au compte peut fournir les quotas par modèle. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Sessions Harness et requêtes DeepSeek identifiables. Une clé d’API est nécessaire pour consulter le solde du compte. |

**≈** signale une estimation. Le coût équivalent de l’API repose sur les tarifs connus. Les tokens sont comptés même en l’absence de tarif. Seule la facture du fournisseur fait foi.

## Ce qui reste sur votre Mac

L’index de consommation reste sur votre Mac. La vérification automatique du quota Codex et l’actualisation des taux de change sont activées par défaut. Les consultations de compte et de prix, la synchronisation facultative et les mises à jour passent par le réseau. Vérifiez les exports et masquez les noms de projets avant de les partager. Ne publiez ni identifiants, ni journaux bruts, ni conversations dans les tickets.

[Liquid Glass · HUD · Ling](./docs/guide.fr.md#desktop)

---

**[Soutenir Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [Signaler un problème ou proposer une idée](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [Signaler une faille en privé](./SECURITY.md) &nbsp; · &nbsp; [Licence](./LICENSE)

Les versions officielles sont gratuites pour un usage personnel et non commercial. Le code source est accessible pour consultation. Toute modification, redistribution ou utilisation commerciale exige une autorisation écrite préalable. Le code tiers conserve sa propre licence. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
