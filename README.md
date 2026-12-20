# VoxelMouche

Jeu de casse voxel en vue à la première personne pour iPhone et iPad, inspiré des
jeux de casse voxel : on s'infiltre dans un domaine de luxe — villa,
aile est, pool house, jardins, maisons voisines — on détruit tout
ce qui peut l'être, murs, meubles, verre, et on ressort avant que
l'alarme ne sonne trop fort. Direction artistique « Plan de casse » :
papier blanc, encre, gris sobres, orange réservé au gameplay.

Écrit en Swift natif + Metal, sans moteur tiers, sans assets : les sons,
la musique et l'icône sont générés par le code.

## Fonctionnalités (V1)

- **Mode histoire** : 3 missions dans le domaine, avec objectifs
  progressifs et outils débloqués au fil des missions. 10 objets de
  butin répartis entre la villa, l'aile est, le pool house et les
  deux maisons voisines ; 10 caméras surveillent le domaine.
- **Mode sandbox** : tout est débloqué dès le départ, avec plusieurs
  emplacements de sauvegarde pour reprendre sa destruction plus tard.
- **Destruction voxel fine** : le monde est une grille de
  704 × 128 × 544 voxels de 0,1 m (70,4 × 12,8 × 54,4 m) ; presque
  tout peut être cassé, creusé ou soufflé, maisons voisines comprises.
- **Feu** : les matériaux inflammables prennent feu et la flamme se propage.
- **Effondrements et gravats** : ce qui n'est plus soutenu tombe ; les morceaux rebondissent puis restent en tas de gravats au sol (dégageables à la masse), au lieu de disparaître. Un voxel non brûlé garde la texture de son matériau d'origine pendant la chute et une fois posé (brique, bois, béton, marbre...) ; seul ce qui a brûlé devient cendre.
- **Caméras et alarmes** : se faire repérer déclenche l'alarme ; pas
  d'ennemis, juste le chrono et la discrétion.
- **Audio 100 % procédural** : casse, explosion, roquette, torche, alarme
  et boucle musicale calme sont synthétisés en code (AVAudioEngine).

## Contrôles tactiles

Paysage uniquement.

- **Joystick gauche** : se déplacer.
- **Glisser à droite de l'écran** : viser.
- **Viseur central** : comme dans les FPS mobiles, l'action vise le centre.
- **Bouton d'action** : utiliser l'outil sélectionné (casser, tirer,
  allumer...), de taille raisonnable pour ne pas masquer l'écran.
- **Bouton de saut** : au-dessus du bouton d'action, en colonne à droite.
- **Barre d'outils** : choisir l'outil ou, en sandbox, un matériau.
- **Matériau sélectionné = construire** : en sandbox, quand un matériau
  est sélectionné, le bouton d'action pose des voxels au lieu de détruire.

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
- **Audio procédural** (`Audio.swift`) : effets et musique synthétisés,
  aucun fichier son.

## Limites honnêtes de la V1

- **Une seule carte** (le domaine et son quartier) et 3 missions ;
  d'autres cartes sont prévues ensuite.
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

- Plus de cartes et de missions (maison, entrepôt, bureau...).
- Véhicules destructibles et conduisables.
- Plus d'outils (explosifs variés, câble, extincteur...).
- Optimisations de rendu et de physique selon les retours sur appareil
  réel (la grande carte reste à valider en fluidité sur iPhone 13 et
  iPad 9).
- Distribution App Store quand le jeu sera assez stable.

## Licence

MIT — voir [LICENSE](LICENSE).
