# Détecter les sauts avec une montre Garmin

## Ce qu'on a appris en fouillant les données (déc. 2026)

**1. Les données Garmin natives ne suffisent pas.**
Sans module spécial, la montre enregistre 1 point par seconde, avec une altitude baro très lissée. Un saut de 5,8 m y apparaît comme une bosse de 1 à 2 m, noyée dans la dérive. Test sur les 22 sessions, avec les 774 sauts Surfr comme référence : au mieux 75 % des sauts retrouvés, mais **90 % de fausses détections**. Inutilisable.

**2. Il faut un programme qui tourne sur la montre et lit les capteurs en direct.**
- L'accéléromètre à 25 Hz n'est accessible qu'à une **app d'activité** (watch-app). Un *data field* comme celui de Surfr n'y a pas droit : la doc Garmin dit que l'appel « fait planter » un data field.
- La Forerunner 255 supporte tout ce qu'il faut : accéléromètre haute fréquence, enregistrement brut (`SensorLogging`), baromètre, GPS et champs perso dans le FIT (`FitContributor`).

**3. En kite, on ne tombe pas en chute libre.**
Sur les 774 sauts Surfr, la relation hauteur / temps en l'air vaut ~0,24·t², contre 1,23·t² en chute libre. Le kite ralentit la descente d'un facteur 5. Conséquences :
- inutile de chercher le « 0 g » de la chute libre ;
- le temps en l'air seul donne une estimation grossière : `h ≈ 0,742 × t + 0,375` (erreur moyenne 0,55 m). On s'en sert en secours si le baromètre ne suit pas.

## L'algorithme v0

| Phase | Signal utilisé |
|---|---|
| Sur l'eau | Le clapot fait vibrer le poignet : la « rugosité » de l'accéléromètre (variation moyenne d'un échantillon à l'autre sur 0,32 s) est élevée |
| Décollage | Pic du « pop » (> 1,6 g), suivi d'un signal qui devient **calme** pendant au moins 0,4 s |
| En l'air | Signal calme |
| Réception | Choc (> 2 g) ou retour du clapot |
| Hauteur | Baromètre : pic d'altitude pendant le saut − altitude médiane des 3 s d'avant. Sinon, estimation par le temps en l'air |
| Distance | GPS au décollage et à la réception |
| Filtres | Temps en l'air entre 1 et 12 s, hauteur ≥ 1 m. Un calme de plus de 12 s (montre posée, pause sur la plage) n'est pas un saut |

**Tous les seuils sont des hypothèses.** Ils n'ont été testés que sur des signaux simulés. Il faut les régler sur de vraies sessions.

## Ce qui est dans le repo

| Dossier | Contenu |
|---|---|
| `detection/jump_detector.py` | Algorithme de référence (Python) |
| `detection/test_jump_detector.py` | Tests sur signaux simulés (`python -m pytest`) |
| `detection/replay_fit.py` | Rejoue une session enregistrée par la montre, compare à une référence |
| `watch/` | L'app montre « Kite Jumps » (Monkey C) : même algorithme, en direct |

L'app montre :
- démarre une activité **kitesurf** avec GPS (bouton START pour démarrer, START pour arrêter et enregistrer) ;
- détecte les sauts en direct, **vibre** à chaque saut et affiche dernier saut, nombre de sauts, record de la session et vitesse ;
- écrit dans le fichier FIT, synchronisé normalement avec Garmin Connect :
  - par saut : `jump_height`, `jump_hangtime`, `jump_distance`, `jump_index` ;
  - en fin de session : `jumps`, `max_jump_height`, `avg_jump_height`, `max_hangtime` ;
  - **les données brutes** : `accel_mag` (25 valeurs/s), `baro_raw` (5 valeurs/s), plus l'accéléromètre 3 axes via SensorLogger. C'est ce qui permet d'améliorer l'algo sans retourner sur l'eau.

Le code compile en contrôle de types strict avec le SDK Connect IQ 9.3.1. Ce n'est vérifié qu'avec une fiche de montre reconstituée : la vraie compilation pour la FR255 et le test dans le simulateur restent à faire sur votre ordi.

## Installer l'app sur ta montre

1. Installer **VS Code** et l'extension **Monkey C** (Garmin).
2. Installer le **Connect IQ SDK Manager** (developer.garmin.com/connect-iq/sdk), se connecter avec son compte Garmin, télécharger le SDK et le device **Forerunner 255**.
3. Dans VS Code : `Monkey C: Generate a Developer Key`.
4. Ouvrir le dossier `kitesurf-app/watch`, puis `Monkey C: Build for Device` → choisir `fr255`. On obtient un fichier `.prg`.
5. Brancher la montre en USB, copier le `.prg` dans `GARMIN/APPS/`, débrancher.
6. L'app « Kite Jumps » apparaît dans la liste des activités.

À tester d'abord dans le simulateur (`Monkey C: Run`), puis sur la montre à terre : démarrer, marcher, sauter sur place, arrêter, vérifier que l'activité arrive bien dans Garmin Connect.

## Protocole pour calibrer l'algo

L'idéal est d'avoir une **vérité terrain** pour chaque saut :

- **Option A, deux montres** : l'un des deux porte sa montre avec Surfr à un poignet, et une 2e montre Garmin avec Kite Jumps à l'autre poignet (ou à côté). On compare ensuite :
  `python replay_fit.py kitejumps.fit --reference surfr.fit`
  → rappel, précision, erreur de hauteur.
- **Option B, vidéo** : l'autre filme depuis la plage, puis on note à la main l'heure de chaque saut.
- **Option C, sans référence** : au moins vérifier que le nombre de sauts détectés correspond à ce qu'on a ressenti, et regarder les fausses détections (chutes, waterstarts, vagues).

Boucle de travail :
1. Session sur l'eau avec l'app → FIT récupéré via Garmin Connect (ou `poc/extract_jumps.py`).
2. `replay_fit.py` pour voir ce que donne l'algo.
3. Changer un seuil dans `jump_detector.py`, relancer le replay, garder ce qui améliore le score.
4. Reporter le changement dans `watch/source/JumpDetector.mc` → nouvelle PR.

Ce qu'on veut apprendre des premières sessions :
- **à quelle vitesse le baromètre se met vraiment à jour** : si `baro_raw` contient 5 fois la même valeur, il ne va qu'à 1 Hz et la hauteur devra s'appuyer davantage sur le temps en l'air ;
- la forme réelle du signal au décollage et à la réception, pour régler les seuils ;
- les fausses détections typiques : chute, waterstart, passage de vague, transition.

## Pistes ensuite
- Utiliser les 3 axes (et le gyroscope) plutôt que la seule norme : rotations, back roll, front roll.
- Fusionner baromètre et temps en l'air avec un poids selon la qualité du signal baro.
- Faire tourner l'algo dans l'app web à partir des données brutes du FIT, pour recalculer les anciennes sessions quand l'algo s'améliore.
