<p align="center">
  <a href="./README.md">English</a> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a> &nbsp;·&nbsp; <a href="./README.ko.md">한국어</a> &nbsp;·&nbsp; <a href="./README.ja.md">日本語</a> &nbsp;·&nbsp; <a href="./README.es.md">Español</a> &nbsp;·&nbsp; <strong>Français</strong> &nbsp;·&nbsp; <a href="./README.de.md">Deutsch</a> &nbsp;·&nbsp; <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/cover-fr.webp" width="696" height="391" alt="Token Lens · Où sont passés vos tokens ce mois-ci ?"></a>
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
  <a href="#start">Installation</a> &nbsp; · &nbsp; <a href="#flow">Usage et coût</a> &nbsp; · &nbsp; <a href="#live">Quota</a> &nbsp; · &nbsp; <a href="#turns">Sessions</a> &nbsp; · &nbsp; <a href="#work">Agents</a> &nbsp; · &nbsp; <a href="#projects">Projets</a> &nbsp; · &nbsp; <a href="#mac">Liquid Glass</a> &nbsp; · &nbsp; <a href="#clients">Compatibilité</a> &nbsp; · &nbsp; <a href="#help">Questions</a>
</p>

<p align="center">
  <a href="./docs/images/0.25/dashboard-operating-en.gif"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/dashboard-fr-dark.webp"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/dashboard-fr-light.webp" width="784" alt="Tableau de bord de Token Lens avec deux quotas, la consommation cumulée et le détail du cache"></picture></a>
  <br><sub>Interface native de macOS · Données de démonstration dans les captures et les vidéos · Les démonstrations supplémentaires utilisent l’interface en anglais</sub>
  <br><sub><a href="./docs/images/0.25/dashboard-operating-en.gif">▶ Voir le tableau de bord en action</a> &nbsp;·&nbsp; <a href="./docs/images/0.25/dashboard-fr-light.png">Mode clair</a> &nbsp;·&nbsp; <a href="./docs/images/0.25/dashboard-fr-dark.png">Mode sombre</a></sub>
</p>

### Démonstration sur Mac · anglais

[**01:00** · Télécharger la bande-annonce](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4) &nbsp; / &nbsp; [**03:12** · Visite guidée](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4) &nbsp; / &nbsp; [**06:19** · Démonstration complète](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4)

[**Chapitres**](./docs/watch.en.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p.mp4)

<a id="flow"></a>

## 61,3 % des tokens pour seulement 6,4 % du coût ?

Sur ce mois de démonstration, le cache a fourni **36,4 millions de tokens sur 59,3 millions**. Aux tarifs des API, ces lectures représentent **6,77 USD** sur un total estimé à **105,11 USD**. Pour ces modèles, lire une entrée en cache coûte moins cher que traiter une nouvelle entrée.

<p align="center">
  <a href="./docs/images/0.25/tour/flow-tokens-en.png"><picture><source media="(prefers-reduced-motion: reduce)" srcset="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/flow-tokens-en.webp"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/flow-en.webp" width="734" alt="Les lectures du cache dans huit projets, en tokens puis en coût estimé sur les mêmes 560 enregistrements"></picture></a>
  <br><sub><a href="./docs/images/0.25/tour/flow-tokens-en.png">Part des tokens · 61,3 %</a> &nbsp; · &nbsp; <a href="./docs/images/0.25/tour/flow-cost-en.png">Part du coût · 6,4 %</a></sub>
</p>

Ouvrez **Flux d’usage** (⌘9). Suivez un ruban du projet au modèle, sélectionnez **Lecture du cache** à droite et passez à **Équivalent API**. En bas, vous voyez la part de la sélection dans le total. Dans le graphique, les pourcentages détaillent la sélection elle-même.

Dans **Flux des requêtes** (⌘2), filtrez par projet ou par modèle. Dépliez une réponse pour comparer la nouvelle entrée, les lectures du cache et la sortie. Vous pouvez exporter uniquement les lignes retenues au format CSV.

<details>
<summary>Combien coûterait le même usage avec un autre modèle ?</summary>

Dans **Session**, sélectionnez une ligne puis **Comparer les coûts des modèles**. Dans cet autre exemple, les mêmes 160 requêtes reviennent à **41,89 USD** avec un tarif et à **4,61 USD** avec l’autre. Seuls les prix unitaires changent. La simulation ne renvoie aucune consigne et ne préjuge pas de la qualité des réponses.

<p><a href="./docs/images/0.25/tour/reprice-en.png">Comparer les deux tarifs ↗</a></p>

</details>

<a id="live"></a>

## Un coup d’œil sans quitter votre éditeur

<p align="center">
  <a href="./docs/images/0.25/tour/capsule-en.webp"><picture><source media="(prefers-reduced-motion: reduce)" srcset="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/minutes-en.webp"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/capsule-en.webp" width="238" alt="La capsule d’un écran sans encoche s’ouvre, passe de ChatGPT à Antigravity et se referme"></picture></a> &nbsp; <a href="./docs/images/0.25/tour/history-en.png"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/history-en.webp" width="362" height="276" alt="Relevés et réinitialisations du quota au-dessus de l’activité locale des projets"></a>
</p>

<p><strong>Mon quota tiendra-t-il jusqu’à la réinitialisation ?</strong><br>Survolez l’encoche ou la capsule en haut de l’écran. Cliquez sur un fournisseur pour consulter le quota restant, l’heure de réinitialisation et, si l’historique est suffisant, une prévision.</p>

<p><strong>Dois-je répondre à l’agent ?</strong><br>Le HUD distingue réponses, questions et demandes d’approbation. Par défaut, les questions et les demandes d’approbation restent visibles.</p>

<p align="center">
  <a href="./docs/images/0.25/tour/reply-en.webp"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/reply-en.webp" width="384" height="93" alt="Une nouvelle réponse apparaît sous l’encoche et se rétracte à la fermeture"></a><br><sub>L’anneau autour de la croix indique le temps restant. Fermer la notification laisse la décision en suspens. &nbsp; <a href="./docs/images/0.25/tour/reply-en.webp">▶ Voir l’animation</a></sub>
</p>

### Mesurez une seule tâche

Avant de remanier le code, lancez **Boost** et choisissez le projet. Les autres sessions continuent de tourner. Le compteur part de zéro, la courbe suit la dernière minute et le tableau de bord conserve le total du jour. L’historique reste disponible à l’arrêt de Boost.

<p align="center">
  <a href="./docs/images/0.25/tour/live-en.png"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/live-en.webp" width="748" height="120" alt="Le compteur Boost et la dernière requête au-dessus des quotas sur cinq heures et sur une semaine"></a>
</p>

<details>
<summary>Comparez le rythme à court et à long terme avec les réinitialisations du quota</summary>

Une rafale de requêtes peut faire bondir les barres à court terme alors que la tendance de fond reste stable. Cliquez sur les barres pour voir les deux périodes. Leur durée s’adapte à l’activité récente.

<p><a href="./docs/images/0.25/tour/pace-en.png">Voir les deux tendances ↗</a></p>

Les barres comptent les tokens locaux. La prévision s’ajuste à chaque relevé du compte. Chaque compte Codex conserve son propre historique de quota. Ouvrez-le pour retrouver les projets actifs au moment d’une réinitialisation.

</details>

<a id="turns"></a>

## Que s’est-il passé au tour 47 ?

Le tour sélectionné a ajouté **12,7 k tokens** et en a lu **7,82 k** dans le cache. Le graphique du haut indique les nouveaux tokens par tour. La courbe du bas suit l’occupation de la fenêtre de contexte. Les pointillés marquent les compressions enregistrées par le client.

<p align="center">
  <a href="./docs/images/0.25/tour/timeline-en.png"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/timeline-en.webp" width="640" height="393" alt="Détail du tour 47, courbe du contexte, limite de 272 k tokens et repères de compression"></a>
</p>

Ouvrez **Session → Chronologie**, puis cliquez sur une barre. Comparez les nouvelles entrées, le raisonnement, les sorties et les lectures du cache avec le graphique du contexte juste en dessous. Sans identifiant de tour, chaque requête apparaît séparément. **Exécution** situe les appels d’outils et les réponses du modèle sur un même axe temporel.

<details>
<summary><strong>Voir la chronologie d’une session de démonstration</strong></summary>

[Voir la session entière ↗](./docs/images/0.25/sessions-en.png)

Classer une session et conserver l’intégralité de sa conversation sont deux réglages distincts. L’enregistrement local chiffré est facultatif. Un autre réglage permet de conserver les entrées et les sorties des outils.

</details>

<a id="work"></a>

## Quel agent attend votre réponse ?

Ouvrez **Agents** (⇧⌘A). Ici, deux sessions sur trois attendent une intervention. Sélectionnez une session pour examiner la tâche, retrouver son application d’origine ou préparer un message pour un outil en ligne de commande local compatible.

<p align="center">
  <a href="./docs/images/0.25/tour/task-en.png"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/task-en.webp" width="678" height="197" alt="Atlas Studio et Orbit Notes attendent une réponse pendant que Gallery poursuit son travail"></a>
</p>

### Où sont passées ces deux minutes et demie ?

Dans **Exécution** (⇧⌘E), le premier token est arrivé après **4,6 secondes**. Les outils ont été actifs **2 min 02 s** sur les **2 min 30 s** de la tâche. Plusieurs barres se chevauchent. Additionner leur durée compterait deux fois les mêmes secondes. Les **28 secondes** restantes ne sont pas attribuées.

<p align="center">
  <a href="./docs/images/0.25/tour/execution-en.png"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/execution-en.webp" width="730" height="202" alt="Commandes, connecteur, recherche et sous-agent en parallèle sur une même échelle de temps"></a>
</p>

<a id="projects"></a>

## Du jour le plus chargé à la carte du mois

Épinglez un jour dans **Tendances** (⌘3), comparez deux périodes et ventilez l’écart de coût par projet ou modèle. Le graphique en cascade montre les variations qui se compensent. Dans **Modèle** (⌘4), comparez vitesse, latence et effort de raisonnement si le client les enregistre.

Cette **carte mensuelle** présente huit projets. La taille d’un cercle reflète le nombre de tokens, sa couleur indique le modèle principal et un trait relie les projets actifs le même jour. Dans **Projet** (⌘5), retrouvez les sessions et les étapes clés de chaque projet.

<p align="center">
  <a href="./docs/images/0.25/tour/atlas-en.png"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/atlas-en.webp" width="370" height="246" alt="Carte mensuelle de huit projets reliés par leurs jours d’activité communs"></a> &nbsp; <a href="./docs/images/0.25/tour/report-en.png"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/report-en.webp" width="280" height="247" alt="Rapport de 204 requêtes sur sept jours avec noms, titres et montants masqués"></a>
</p>

Avant de partager le **rapport hebdomadaire**, choisissez d’afficher ou de masquer les noms des projets, les titres des sessions et les montants. Vérifiez l’aperçu du PNG. Pour un CSV, relisez les horaires, les modèles et les coûts même si vous utilisez des alias.

<details>
<summary>Rejouez une journée projet par projet</summary>

Dans **Heures actives** (⌘7), passez des tokens aux requêtes ou au coût sur la carte thermique. Lancez la lecture d’une journée pour suivre chaque projet sur sa propre ligne. Les périodes sans activité sont sautées.

<p><a href="./docs/images/0.25/tour/heat-en.png">Voir le déroulé de la journée ↗</a></p>

</details>

<a id="mac"></a>

## Liquid Glass, le HUD et Ling sur le bureau

Observez les couleurs du fond d’écran à travers la barre latérale quand la fenêtre se déplace. Dans **Réglages → Apparence**, réglez la transparence et le quadrillage. Pour le HUD, choisissez le matériau, l’éclairage en activité et au repos, ainsi que la durée des notifications.

<p align="center">
  <a href="./docs/images/0.25/tour/glass-en.webp"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/glass-en.webp" width="295" height="195" alt="Une fenêtre native Liquid Glass se déplace sur le bureau du Mac"></a> &nbsp; <a href="./docs/images/0.25/tour/ling-en.webp"><img src="https://raw.githubusercontent.com/Wiiokk/TokenLens/main/docs/images/0.25/preview/ling-en.webp" width="345" height="194" alt="Ling saute dans l’anneau du signal à la fin de la bande-annonce"></a><br><sub>Dans la bande-annonce, Liquid Glass filmé sur Mac à 00:15 et le saut de Ling à 00:55</sub>
</p>

Invitez **Ling** sur le bureau depuis la barre latérale. Lancez un minuteur de concentration, consultez l’usage du jour ou offrez-lui un en-cas. Un cœur indique ses préférés.

<p><a href="./docs/images/0.25/tour/companion-en.png">Voir le minuteur de 25 minutes de Ling et l’usage du jour par modèle ↗</a></p>

<a id="start"></a>

## Démarrer en trois étapes

1. Téléchargez et décompressez le ZIP, puis placez **Token Lens.app** dans Applications. L’app est signée localement et n’a pas été notariée par Apple. Si elle est déjà installée, choisissez **Rechercher des mises à jour** dans l’app.
2. Ouvrez **Sources de données** et vérifiez que les relevés du dossier du client sont lisibles. Le comptage local fonctionne sans clé d’API.
3. Sélectionnez un fournisseur et une période. Appuyez sur **⌘2** pour examiner une requête. Gardez la langue du système ou choisissez l’une des huit langues dans **Réglages → Général**.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [Guide d’utilisation](./docs/guide.fr.md)

<a id="clients"></a>

## Clients compatibles

| Clients compatibles | Informations disponibles |
| --- | --- |
| **ChatGPT / Codex** | Sessions Codex actives et archivées, historique des quotas par compte et limites partagées si le fournisseur les indique. Les seuls relevés locaux de Codex ne permettent pas de mesurer l’utilisation du chat web. |
| **Claude** | Utilisation de Claude Code et de Cowork, limites communiquées et synchronisation facultative des conversations claude.ai. |
| **Antigravity** | Étapes avec données de consommation sur ordinateur, dans l’IDE et en ligne de commande. Une CLI compatible connectée au compte peut fournir les quotas par modèle. |
| **DeepSeek** | Sessions Harness et requêtes DeepSeek identifiables. Une clé d’API est nécessaire pour consulter le solde du compte. |

**≈** signale une estimation. Le coût équivalent de l’API repose sur les tarifs connus. Les tokens sont comptés même en l’absence de tarif. Seule la facture du fournisseur fait foi.

Antigravity regroupe l’activité par client et peut réunir plusieurs fournisseurs de modèles. Certaines requêtes figurent aussi dans les autres vues. Additionner les quatre totaux risque de les compter deux fois.

<a id="help"></a>

## Questions fréquentes

<details>
<summary>Des fichiers ont été détectés. Pourquoi le tableau de bord est-il vide ?</summary>

Vérifiez le service et les dates, puis recherchez des enregistrements récents contenant des données d’usage dans **Sources de données** (⌘8). Les journaux Codex compressés nécessitent **zstd**. Une fois l’écriture terminée, appuyez sur **⌘R**.

</details>

<details>
<summary>Les tokens sont visibles. Pourquoi un tiret à la place du quota ?</summary>

Le journal local peut contenir l’usage avant que le service ne communique une limite. Vérifiez le compte connecté et l’heure du dernier relevé. Un tiret indique que la mesure manque. Il peut rester du quota.

</details>

<details>
<summary>Où trouver le tarif d’un nouveau modèle ?</summary>

Recherchez l’identifiant exact du modèle dans **Réglages → Tarification** et vérifiez les règles locales. Les tokens sans tarif restent dans les graphiques. Le coût regroupe uniquement les montants calculables.

</details>

## Ce qui reste sur votre Mac

L’index de consommation reste sur votre Mac. La vérification automatique du quota Codex et l’actualisation des taux de change sont activées par défaut. Les consultations de compte et de prix, la synchronisation facultative et les mises à jour passent par le réseau. Vérifiez les exports et masquez les noms de projets avant de les partager. Ne publiez ni identifiants, ni journaux bruts, ni conversations dans les tickets.

[Liquid Glass · HUD · Ling](./docs/guide.fr.md#desktop)

---

**[Soutenir Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [Signaler un problème ou proposer une idée](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [Signaler une faille en privé](./SECURITY.md) &nbsp; · &nbsp; [Licence](./LICENSE)

Les versions officielles sont gratuites pour un usage personnel et non commercial. Le code source est accessible pour consultation. Toute modification, redistribution ou utilisation commerciale exige une autorisation écrite préalable. Le code tiers conserve sa propre licence. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
