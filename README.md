# VoxelMouche

Jeu de casse voxel en vue à la première personne pour iPhone et iPad, inspiré des
jeux de casse voxel : on s'infiltre dans un domaine de luxe isolé —
villa, aile est, pool house, jardins, collines et port, sans ville
autour — on détruit tout
ce qui peut l'être, murs, meubles, verre, et on ressort avant que
l'alarme ne sonne trop fort. Direction artistique « Plan de casse » :
papier blanc, encre, gris sobres, orange réservé au gameplay.

Écrit en Swift natif + Metal, sans moteur tiers, sans assets : les sons,
la musique et l'icône sont générés par le code.

## Fonctionnalités (V1)

- **Mode histoire** : 3 missions dans le domaine, avec objectifs
  progressifs et outils débloqués au fil des missions. 10 objets de
  butin répartis entre la villa, l'aile est, le pool house,
  l'orangeraie et le hangar du port ; 10 caméras surveillent le
  domaine, le port et le chemin des collines.
- **Mode sandbox** : tout est débloqué dès le départ, avec plusieurs
  emplacements de sauvegarde pour reprendre sa destruction plus tard.
- **Destruction voxel fine** : le monde est une grille de
  704 × 128 × 544 voxels de 0,1 m (70,4 × 12,8 × 54,4 m) ; presque
  tout peut être cassé, creusé ou soufflé, du mobilier au bateau du port.
- **Villa isolée, relief et port** : aucune ville autour. Le domaine
  est entouré de petites montagnes sculptées (sommets jusqu'à
  ~8 m au-dessus du jardin, chemins en lacets, belvédère, refuge,
  tunnel voûté, ruisseau) et, au sud-est, d'un port complet : quai
  avec hangar, grue portique jaune et conteneur suspendu, bassin
  d'eau, bateau de pêche détaillé, jetée, digue et phare. L'eau est
  non solide : on marche au fond peu profond et on ressort par les
  escaliers immergés (pas de nage). Props destructibles partout :
  voitures sculptées du domaine, chantier d'entretien, mobilier
  intérieur détaillé pièce par pièce, végétation dense.
- **Portes qu'on peut ouvrir** : 21 portes du domaine (entrée,
  pièces, aile est, pool house, orangeraie, sauna...) s'ouvrent et se
  ferment en visant le battant de près : le bouton d'action devient
  OUVRIR/FERMER, le battant pivote puis se plaque au mur, collision
  réelle ouverte comme fermée. Une porte détruite reste détruite.
  Le coffre des missions 2/3 reste scellé. Dans le créateur, on peut
  aussi placer ses propres portes.
- **Feu** : les matériaux inflammables prennent feu et la flamme se propage.
- **Effondrements et gravats** : ce qui n'est plus soutenu tombe ; les morceaux rebondissent puis restent en tas de gravats au sol (dégageables à la masse), au lieu de disparaître. Un voxel non brûlé garde la texture de son matériau d'origine pendant la chute et une fois posé (brique, bois, béton, marbre...) ; seul ce qui a brûlé devient cendre.
- **Caméras et alarmes** : se faire repérer déclenche l'alarme ; pas
  d'ennemis, juste le chrono et la discrétion.
- **Audio 100 % procédural** : casse, explosion, roquette, torche, alarme
  et boucle musicale calme sont synthétisés en code (AVAudioEngine).
- **Créateur de map** : jusqu'à 12 maps du joueur, depuis un terrain
  vide délimité de 36 × 32 m (sol quadrillé façon plan, haie
  périmétrale) ou une copie complète du domaine. Édition en vol libre
  (joystick + monter/descendre, visée au viseur central) :
  construire / détruire / peindre au pinceau sphérique
  (0,1 à 1,5 m), palette complète de 34 matériaux, annuler/rétablir
  (12 coups). Placement du spawn, du point de fuite, de butins
  (valeur réglable), de caméras (orientation réglable) et de panneaux
  d'alarme ; sélection par parcours ou par visée, déplacement,
  suppression. Réglages de mission (butin requis, chrono d'alarme
  60–180 s, jour/crépuscule/nuit) et validation lisible avant de
  jouer : spawn et fuite sains obligatoires, butin requis pour le
  test mission, avertissements si aucune caméra/panneau. Test
  immédiat en mission (caméras, détection, alarme, chrono, fuite —
  détruire un panneau d'alarme remet la détection à zéro ou ajoute
  20 s au chrono) ou en sandbox, avec retour à l'édition sans perdre
  ses modifications : le test détruit une copie, la map éditée reste
  intacte. Sauvegarde automatique et manuelle, format versionné
  « VMM1 » (métadonnées JSON + grille RLE « VMW1 » inchangée) dans
  `Documents/Maps/` ; renommer, dupliquer, supprimer (avec
  confirmation) depuis la liste des maps. Les sauvegardes sandbox et
  la progression histoire ne sont pas touchées.

## Outils

Cinq outils en main, modèles voxel détaillés dans la palette
« Plan de casse » (acier, encre, papier, orange sécurité), tous
dans la même enveloppe à l'écran (0,30 × 0,44 en unités locales)
et animés en un seul groupe rigide en espace caméra : changer
d'outil ne change ni la taille ni la place dans le HUD.

- **Masse** : manche en escalier à anneaux orange, tête massive à
  faces d'impact claires et bande orange. Geste armé puis frappe
  franche, souffle dans l'air, éclats et poussière aux couleurs
  du matériau cassé, clang métallique sur ce qui est trop dur.
- **Chalumeau** : bouteille à bandes, manomètre, robinet en croix,
  tuyau, buse en escalier. Flamme en couches quand on coupe,
  étincelles qui retombent, fumée, lueur portée sur le mur,
  micro-vibration tenue.
- **Explosif** : trois pains sanglés, écran minuteur clignotant,
  poignée, antenne. Pose lisible sur la surface (même modèle
  détaillé une fois posé, écran vers l'extérieur, clignotement
  qui s'accélère), double bip d'armement.
- **Lance-roquettes** : tube octogonal, bouche renforcée, ogive
  orange, viseur, rail latéral, deux poignées. Recul d'un bloc,
  flash de bouche, souffle arrière, roquette en vol détaillée
  (ailettes, flamme) avec traînée de fumée et d'étincelles.
- **Cube matériau** (sandbox) : cadre d'arêtes encre, motif propre
  à chaque matériau (agrégat du béton, grain du bois, mortier de
  la brique, reflets du verre), tenu en main avec manchette orange.

Les icônes de la barre d'outils reprennent les silhouettes des
modèles en trait de plan, noms entiers jamais tronqués
(« Lance-roquettes » sur deux lignes). Cadences, dégâts, portées
et munitions sont inchangés ; seuls le ressenti (animations,
effets, haptique, sons par outil) a été retravaillé.
- **Ambiance « Plan de casse »** : chaque mode a son heure — plein jour
  (menu, mission 1, sandbox), fin d'après-midi à soleil bas et ombres
  longues (mission 2), nuit de gala à la lune (mission 3). Ciel de plan
  à nuages plats au contour encre, étoiles et lune dessinée au compas,
  occlusion ambiante dans les angles, ombres douces, reflets sur le
  métal, le marbre, le verre et la piscine, brume basse la nuit, feu
  qui éclaire vraiment les pièces et voile orange pulsé quand l'alarme
  sonne. La matière vit : poussière de casse qui gonfle et dérive au
  vent, fumée de feu qui monte, braises, motes en suspension.
  Côté son, des couches d'ambiance synthétisées se croisent en fondu :
  vent et oiseaux du domaine le jour, grillons et chouette la nuit,
  intérieur feutré sous un toit, crépitement du foyer proche, et
  pendant le chrono une tension grave dont le cœur accélère — la
  musique s'efface alors pour ne jamais couvrir les outils.

## Contrôles tactiles

Paysage uniquement.

- **Joystick gauche** : se déplacer.
- **Glisser à droite de l'écran** : viser.
- **Viseur central** : comme dans les FPS mobiles, l'action vise le centre.
- **Bouton d'action** : utiliser l'outil sélectionné (casser, tirer,
  allumer...), de taille raisonnable pour ne pas masquer l'écran.
  Viser une porte de près le transforme en OUVRIR/FERMER.
- **Bouton de saut** : au-dessus du bouton d'action, en colonne à droite.
- **Barre d'outils** : choisir l'outil ou, en sandbox, un matériau.
- **Matériau sélectionné = construire** : en sandbox, quand un matériau
  est sélectionné, le bouton d'action pose des voxels au lieu de détruire.
- **Créateur de map** : joystick = voler dans la direction du regard,
  glisser à droite = viser, boutons Monter/Descendre, bouton d'action
  = appliquer le pinceau (maintenir pour peindre en continu) ou
  placer l'objet choisi au viseur. Barre du haut : Construire /
  Détruire / Peindre / Objets, annuler/rétablir, Menu (validation,
  réglages, sauvegarder, tester).

## Récupérer et installer l'IPA

Chaque push sur `main` compile le jeu sur GitHub Actions et publie une
**IPA non signée** :

- dans les **Releases** du repo (`VoxelMouche-0.1.0-unsigned.ipa`), ou
- dans les **Artifacts** du run GitHub Actions (`VoxelMouche-ipa`).

L'IPA n'est pas signée : il faut la signer soi-même avec son propre
certificat de développeur Apple avant de l'installer sur son iPhone ou son iPad.
Aucun certificat, aucune clé et aucun identifiant Apple ne se trouvent
dans ce repo — et il ne faut jamais en committer.

Configuration requise : iPhone ou iPad sous iOS / iPadOS 17 minimum.
Le support iPad (interface adaptée au grand écran, résolution de rendu
plus prudente pour les puces plus anciennes comme l'A13 de l'iPad 9)
reste à valider sur appareil réel.

## Compiler soi-même

### En CI (GitHub Actions)

Le workflow `.github/workflows/build.yml` fait tout, sur `macos-latest` :
installation d'XcodeGen, génération de l'icône
(`scripts/make_icon.py`, Python stdlib uniquement), génération du projet,
compilation `iphoneos` sans signature, packaging en `.ipa`, publication
de l'artefact et de la release.

### En local (Mac avec Xcode)

```sh
brew install xcodegen
python3 scripts/make_icon.py
xcodegen generate
open VoxelMouche.xcodeproj
```

Le projet Xcode n'est pas versionné : il est régénéré depuis
`project.yml` (XcodeGen). L'icône non plus : elle est générée par le
script, le repo ne contient que du texte.

## Architecture

- **Swift natif + Metal**, iOS 17, iPhone + iPad, paysage.
- **Rendu par ray-marching voxel** dans un shader Metal : pas de maillage
  à reconstruire quand on casse, la grille est lue directement par le GPU.
- **Grille de 704 × 128 × 544 voxels** de 0,1 m (soit
  70,4 × 12,8 × 54,4 m, 49 millions de voxels) : grille CPU et
  texture GPU de 49 Mo chacune, ~104 Mo persistants au total avec
  les structures d'accélération.
- **DDA hiérarchique** : deux textures d'occupation (briques de
  8³ voxels, super-briques de 32³) permettent au shader de sauter le
  vide d'un coup au lieu de marcher voxel par voxel dans le ciel ;
  distance de vue, fog et distance d'ombre s'adaptent au temps GPU
  mesuré (palier haut sur A15, moyen sur l'A13 de l'iPad 9).
- **Uploads partiels** : seules les zones modifiées de la grille et
  de l'occupation sont ré-uploadées au GPU, zone par zone.
- **Physique simplifiée** : effondrement localisé (seules les
  composantes qui touchaient un voxel retiré sont examinées, jamais
  un balayage des 49 millions de voxels), débris et propagation du
  feu calculés côté CPU sur la grille.
- **Sauvegardes** : format RLE « VMW1 » inchangé, dimensions dans
  l'en-tête. Les anciennes sauvegardes 240 × 90 × 180 sont migrées
  automatiquement : le domaine neuf est reconstruit et l'ancienne
  destruction est recollée à l'échelle de la villa agrandie.
- **Maps du joueur** (`MapEditor.swift`) : la grille reste fixe
  704 × 128 × 544 pour toutes les maps (renderer et DDA inchangés,
  ~104 Mo persistants, aucune seconde grille) ; le terrain vide est
  une parcelle délimitée de 360 × 320 voxels au centre, la copie du
  domaine utilise la grille entière. Fichier « VMM1 » versionné :
  en-tête + métadonnées JSON (nom, emprise, spawn/fuite, butins,
  caméras, panneaux, portes, réglages) + grille « VMW1 ». L'annulation est
  plafonnée (12 coups, 250 000 voxels, ~4 Mo) et le test d'une map
  recharge un instantané intact au retour à l'édition.
- **Audio procédural** (`Audio.swift`) : effets et musique synthétisés,
  aucun fichier son.
- **Audio procédural** (`Audio.swift`) : effets, musique et couches
  d'ambiance (jour/nuit/intérieur/tension/feu) synthétisés, aucun
  fichier son. Les boucles d'ambiance sont générées en arrière-plan
  au lancement et fondées sans couture ; leurs volumes suivent
  l'heure, l'intérieur/extérieur, l'alarme et le feu de proximité.
- **Ambiance dans le shader** : l'heure du plan (`daylight`) pilote
  soleil/crépuscule/lune, ciel, fog de profondeur et de hauteur,
  occlusion ambiante voxel (4 lectures au palier bas, 8 au-dessus),
  pénombre d'ombre sans second rayon, spéculaire par matériau et
  grade final encre/papier chaud le jour, matériaux procéduraux
  riches par famille (pavés, brique, bois de quai, rocher en strates,
  eau à caustiques) fondus avec la distance anti-moiré — sans aucun
  uniform supplémentaire, le
  layout Swift↔Metal est inchangé. Les émissions de particules
  (fumée, braises, poussière, motes) sont dimensionnées par le même
  palier qualité mesuré que la distance de vue.

## Limites honnêtes de la V1

- **Une seule carte d'histoire** (la villa isolée, ses collines et son port) et
  3 missions ; le créateur de map permet en plus de construire et
  tester ses propres maps (pas de partage entre joueurs pour
  l'instant, et l'accessibilité spawn → butins → fuite n'est pas
  prouvée automatiquement : c'est le test mission qui la vérifie).
- **Effondrement localisé** : une structure flottante construite en
  sandbox loin de toute casse reste en l'air jusqu'à ce qu'on casse
  quelque chose qui la touche. En mission, couper un pilier fait
  toujours tomber ce qu'il portait.
- **Pas de véhicules** pour l'instant (prévus après la V1).
- **Physique simplifiée** : effondrements et débris sont approximatifs,
  pas une simulation rigide complète.
- **Non testé pour l'App Store** : la V1 est distribuée en IPA non
  signée à signer soi-même ; la soumission App Store viendra plus tard.

## Roadmap

- Plus de cartes et de missions (maison, entrepôt, bureau...), et
  partage des maps du créateur entre joueurs.
- Véhicules destructibles et conduisables.
- Plus d'outils (explosifs variés, câble, extincteur...).
- Optimisations de rendu et de physique selon les retours sur appareil
  réel (la grande carte reste à valider en fluidité sur iPhone 13 et
  iPad 9).
- Distribution App Store quand le jeu sera assez stable.

## Licence

MIT — voir [LICENSE](LICENSE).
