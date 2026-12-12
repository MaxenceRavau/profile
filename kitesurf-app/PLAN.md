# Kite Jump Tracker : plan de construction

Objectif : une app « à la Surfr » pour voir nos sauts de kitesurf (hauteur, temps en l'air, distance, vitesse d'approche), nos sessions et nos progrès, à partir des données de nos montres Garmin. Et apprendre à construire une app **à deux**, avec des PR et des revues de code.

---

## 1. Est-ce qu'on peut récupérer la data Garmin ? Oui (testé)

Testé sur un vrai compte (Forerunner 255, 22 sessions de kite entre mai 2025 et oct. 2026) :

| Ce qu'on récupère | D'où ça vient |
|---|---|
| Liste des sessions (date, spot, distance, vitesse max, FC, calories) | Garmin Personal API, `activitylist-service` |
| Trace GPS seconde par seconde, vitesse, altitude baro, FC | Fichier FIT original (`download-service/files/activity/{id}`) |
| **Chaque saut** : hauteur, temps en l'air, distance, vitesse d'approche, cap, GPS début/fin, courbe du saut | **Developer fields** écrits dans le FIT par la data field Connect IQ de Surfr |

Résultat sur ce compte : **774 sauts lus**. Record : **5,83 m** à Hyères le 17/08/2026 (4,8 s en l'air, 36,6 m de distance, approche à 24 km/h). Le nombre de sauts de chaque session correspond au `jumpcount` noté par Surfr.

Ce qu'il faut savoir :

1. **Garmin ne calcule pas les sauts lui-même** sur une Forerunner 255. Ils viennent de la data field Surfr, installée sur la montre, qui les enregistre dans le fichier FIT. Tant que cette data field tourne pendant la session, notre app peut les lire, même sans passer par l'app Surfr payante. La dernière session (24/10/2026) en contient encore.
2. **Le format n'est pas documenté.** On l'a reconstruit à la main (`jump = [hauteur, temps en l'air, distance, ?]`). Surfr peut le changer du jour au lendemain, ou bloquer la data field sans abonnement. C'est une dépendance fragile : la phase 4 sert à s'en passer.
3. **Accès Garmin** :
   - *Personal API* (ce qu'on a utilisé) : chacun crée **sa propre clé** sur connect.garmin.com → Paramètres → Personal API Token. Parfait pour nous deux, pas pour une app publique.
   - *Garmin Connect Developer Program* (Activity API, OAuth) : pour une vraie app ouverte à d'autres utilisateurs. Il faut faire une demande à Garmin et être accepté.
   - *Upload manuel du .fit* (export depuis Garmin Connect) : zéro dépendance, idéal pour démarrer.

Le script de preuve de concept est dans [`poc/extract_jumps.py`](poc/extract_jumps.py).

---

## 2. Stack proposée (simple, gratuite, bonne pour apprendre)

| Brique | Choix | Pourquoi |
|---|---|---|
| App | **Next.js + TypeScript** (web, installable sur le téléphone en PWA) | Un seul langage partout, pas de store à gérer, tourne sur mobile |
| Lecture FIT | **`@garmin/fitsdk`** (SDK officiel Garmin en JS) | Décode les developer fields, directement dans le navigateur |
| Graphiques / carte | Recharts + Leaflet (OpenStreetMap) | Gratuits, simples |
| Données + comptes (phase 2) | **Supabase** (Postgres + login) | Gratuit, permet de comparer nos sauts |
| Hébergement | **Vercel** | Une URL de preview pour **chaque PR** : on teste la PR de l'autre sur son téléphone avant de valider |
| CI | GitHub Actions : lint, typecheck, tests | Aucune PR ne casse `main` |

Alternative si on veut une vraie app mobile native : Expo / React Native. À garder pour plus tard, le web suffit pour la V1.

---

## 3. Feuille de route

> **Mise à jour : la détection des sauts devient la priorité.** L'app montre v0 et l'algorithme sont dans `watch/` et `detection/`. Tout est expliqué dans [DETECTION.md](DETECTION.md). Les phases web ci-dessous restent valables en parallèle : l'app web lira les champs `jump_*` écrits par notre app montre au lieu de ceux de Surfr.

### Phase 0 : mise en place (1 soirée, à deux)
- Créer un repo dédié (ex. `kite-jump-tracker`), s'ajouter mutuellement comme collaborateurs.
- Protéger `main` : PR obligatoire, 1 review approuvée, CI verte.
- Ajouter un template de PR, un `README`, un `CONTRIBUTING.md` (conventions ci-dessous).
- Créer un GitHub Project (tableau Todo / In progress / Review / Done) avec les issues de la phase 1.

### Phase 1 : MVP « je dépose mon .fit, je vois mes sauts » (2–3 semaines)
- Page d'upload d'un fichier `.fit` (glisser-déposer).
- Parser : session + sauts (porter `extract_jumps.py` en TypeScript), avec **tests unitaires** sur un vrai fichier FIT de test.
- Page session : nombre de sauts, saut max, moyenne, temps en l'air max, vitesse max, distance.
- Liste des sauts triable + graphique hauteur par saut.
- Carte de la trace GPS avec les sauts placés dessus.
- Tout est stocké en local (navigateur) : pas encore de backend.

### Phase 2 : comptes et partage (2–3 semaines)
- Login (Supabase Auth), sessions sauvegardées en base.
- Page « Mes stats » : records perso, progression par mois, par spot.
- Classement entre potes (saut le plus haut, plus long temps en l'air, par spot / par semaine).

### Phase 3 : synchro Garmin automatique
- Chacun colle sa clé Personal API (chiffrée, côté serveur) → import automatique des nouvelles sessions de kite.
- Si on veut ouvrir l'app à d'autres : demande au Garmin Connect Developer Program pour l'OAuth.

### Phase 4 : notre propre détection de sauts (démarrée, voir DETECTION.md)
- Écrire **notre propre data field Connect IQ** (langage Monkey C) qui détecte les sauts avec l'accéléromètre (jusqu'à 25 Hz) et le baromètre de la montre, et les écrit dans le FIT.
- Calibrer notre algo en le comparant aux sauts Surfr sur les mêmes sessions (on a déjà 774 sauts de référence).
- Résultat : plus aucune dépendance à Surfr.

---

## 4. Comment bosser à deux (le vrai objectif)

**Règles de base**
- Une issue = une branche = une PR. Nom de branche : `feat/upload-fit`, `fix/jump-dedup`…
- Petites PR (moins de 300 lignes idéalement) : plus faciles à relire, moins de conflits.
- **Personne ne merge sa propre PR** : l'autre relit, commente, approuve.
- Commits clairs (`feat: ...`, `fix: ...`, `test: ...`).
- On rebase / merge `main` souvent pour éviter les gros conflits.

**Découpage pour ne pas se marcher dessus**
- Au début, chacun prend une couche : l'un le **parsing / les données** (`lib/fit/`), l'autre l'**UI** (`app/`). On se met d'accord sur un type partagé `Session` / `Jump` dans une première PR commune.
- Toutes les 2–3 issues, **on échange les rôles** pour que chacun touche à tout.
- Une fois par semaine : 20 min de « démo + planning » (ce qui a été mergé, issues de la semaine).

**Exercices utiles à faire exprès**
- Faire une review avec au moins une demande de changement, et la traiter.
- Provoquer un conflit Git sur le même fichier et le résoudre ensemble.
- Ajouter un test qui échoue, puis la correction dans une PR suivante.

---

## 5. Premières issues à créer

1. `chore` : initialiser Next.js + TypeScript + ESLint + Prettier
2. `chore` : CI GitHub Actions (lint, typecheck, tests) + protection de `main`
3. `feat` : types `Session` et `Jump` partagés
4. `feat` : parser FIT → `Session` + `Jump[]` avec `@garmin/fitsdk`, + tests sur un fichier de test
5. `feat` : page d'upload d'un `.fit`
6. `feat` : résumé de session (cartes de stats)
7. `feat` : tableau des sauts triable
8. `feat` : graphique hauteur par saut
9. `feat` : carte Leaflet de la trace + position des sauts
10. `docs` : README (installer, lancer, contribuer)

Répartition suggérée : 1, 3, 4, 7, 9 pour l'un et 2, 5, 6, 8, 10 pour l'autre. La 3 se fait ensemble en premier.

---

## 6. Points d'attention
- **Vie privée** : les FIT contiennent la position GPS exacte. Pas de fichiers réels de quelqu'un d'autre dans le repo, et repo privé tant qu'on y met des fichiers de test réels.
- **Clés API** : jamais dans le code ni dans Git. Utiliser `.env.local` (ignoré par Git) et les variables d'environnement de Vercel.
- **Surfr** : on lit nos propres fichiers, mais leur algo et leur format leur appartiennent. Pour une app publique, il faudra la phase 4 ou leur accord.
