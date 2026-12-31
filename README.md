# VoxelMouche

Jeu de casse voxel en vue à la première personne pour iPhone et iPad :
on s'infiltre au lever du soleil dans la **Villa Côtière**, grande
villa ultra-moderne en bord de mer d'un collectionneur d'art passionné
de course automobile (tout est procédural, aucun asset copié),
on vole ses tableaux et on s'enfuit par la mer.
Direction artistique « Plan de casse » pour l'interface ; le ciel, lui,
vise le réalisme atmosphérique.

Écrit en Swift natif + Metal, sans moteur tiers, sans assets : les sons,
la musique et l'icône sont générés par le code.

## Les Ruines de Cap-Saphir (mode histoire)

Histoire 100 % originale. Sacha Morel, ancien démolisseur
indépendant, découvre que le syndicat immobilier Zénith BTP et le
commissaire Marc Delorme provoquent de faux effondrements pour
racheter les quartiers de Cap-Saphir. Milo « Le Carrossier »
répare et vend, Nora Haddad brouille les réseaux depuis sa
péniche, Viktor Krol blanchit l'argent à la Villa Côtière, Élise
Varenne tient les docks.

- **QG déplaçable, monde unifié** : le QG est un lieu de la
  map 1920 × 1536 m, pas une île séparée — départ au Hangar
  Côtier (côte nord-ouest), puis propriétés achetables (Villa
  Côtière, maison d'amis, loft des docks, atelier de l'Est,
  penthouse, ferme, Villa du Sud, Villa du Cap du Phare, Villa
  du Cap Lointain) — acheter déplace le QG **et le PC** (spawn,
  garage, trophées, mails, contrats, réparations) au site réel
  de la propriété. Depuis le QG, quartiers, commerces et
  propriétés sont accessibles à pied ou en voiture, sans
  téléportation ; même delta persistant que l'open world. Les
  deltas des anciens hubs séparés sont migrés une fois, translatés
  vers le site de chaque propriété (ravage conservé, archives).
  Visite libre avant achat : portes des propriétés
  ouvrables sans verrou, panneau à vendre à côté de la porte
  (jamais dans le passage) qui disparaît dès l'achat, achat
  confirmé depuis le panneau ou direct au PC. Géographie
  littérale de la carte de référence, à l'échelle ×1,5
  (1920 × 1536 m) : villa en île au centre de sa baie,
  Hangar Côtier nord-ouest, Villa du Cap du Phare au nord,
  Docks de l'Anse sud-ouest, ateliers et casse auto au sud,
  circuit de course sud-est, Centre-Ville et front de mer à
  l'est, reliés par routes et ponts ; caps avec pontons. **Bateaux conduisibles** aux pontons (villa,
  hangar, docks, villa du Sud, deux caps) : première
  personne, flottabilité sur la houle, sillage, collisions et
  destruction voxel, sauvegarde. **Vraie eau** : surface
  translucide animée, nage, plongée, respiration 18 s,
  courants de baie, éclaboussures, voitures immergées qui
  flottent mal moteur noyé. Côtes **irrégulières** : baie
  centrale, chenaux, plages et îles au large, visibles sur
  la mini-map. Le PC donne accès aux **MAILS**,
  **CONTRATS**, **ATELIER / BOUTIQUE**, **PROPRIÉTÉS** et
  **MAPS SPÉCIALES**. Accepter un contrat passe par un écran de
  chargement Plan de casse : sauvegarde du delta du QG,
  déchargement complet des briques et du GPU, génération de la
  map, upload de la zone proche du spawn (104 m, trié par
  distance), spawn — la ville lointaine finit en arrière-plan
  budgété, jamais le hub et la mission en mémoire en même
  temps. Profil de chargement par étape au menu dev.
- **Partie 1 — 5 contrats** : Dernier coup de masse (tutoriel),
  Court-circuit au dépôt, La Villa Côtière (tableaux, passage de
  la bibliothèque, disque dur chiffré, cinéma secret),
  Brouillage de piste (relais et cargaison truquée), Hangar
  encerclé (évasion du QG). Transition par la corniche au lever
  du soleil, skyline HLOD de Cap-Saphir dans la brume.
- **Partie 2 — Open world énorme 1920 × 1536 m** (carte de
  référence 1280×1024 à l'échelle ×1,5 par axe) : quartiers
  historiques relocalisés sur le plan (villa île centre,
  hangar nord-ouest, cap nord, docks sud-ouest, ateliers sud,
  circuit sud-est, centre-ville est), spawn instantané, puis
  **16 quartiers streamés chunk par chunk** à l'approche — Port
  Brumeux, Ville Haute, Forêt de l'Observatoire, Lac Verger,
  Plaine Sud, Station Sud, Cap du Phare, Ville Neuve, Quartier
  des Cimes, Forêt Haute, Lac Miroir, Bourg de l'Ouest, Plaine
  Profonde, Station du Large, Cap Lointain, Port du Nord-Est —
  reliés par routes, ponts sur les chenaux et une diagonale en
  escalier. Lots urbains **irréguliers** (largeurs, profondeurs,
  hauteurs et retraits variables, rues décalées, diagonales,
  places et parcs), silhouettes HLOD par lot avant génération.
  **Mini-map Plan de casse** dans le coin (nord fixe, joueur et
  orientation, objectif, QG, commerces, propriétés, police ;
  échelle intérieur/extérieur/véhicule, toggle dev Carte).
  Macro-chunks 32×32 m (60×48), fenêtre active 3×3 destructible
  et simulée, anneau 5×5 résident, génération budgétée
  (1 chunk / 0,12 s, plus proche d'abord), briques hors anneau
  évincées en snapshots RLE bornés à 12 Mio, déchargement des
  chunks régénérables sous pression mémoire, delta CSD2 global
  + **delta persistant par chunk** dans le stockage utilisateur
  (anciens deltas/sauvegardes 1280×1024, 640×512, 320×256 et
  160×128 migrés par zones vers le plan littéral, progression
  conservée, hors-zone archivé `.pre-literal`). Index de
  briques en **code combiné UInt16** et hashes pristine 16 bits
  pour tenir le budget iPad 9. Actes I « Permis de casser », II « Terrain
  glissant », III « Tout raser, tout rebâtir », puis épilogue
  sandbox : courses chronométrées, contrats express « Zéro
  trace », 22 secrets.
- **Alerte 1 à 5 étoiles, police avec IA** : états patrouille,
  poursuite, recherche et abandon ; mémoire de la dernière
  position vue (pas de GPS à travers les murs), perception par
  ligne de vue échelonnée, fouille de zone en anneaux. Après
  perte de contact, recherche de 12 s (1★) à 75 s (5★), puis
  abandon par palier d'étoile. Renforts bornés par étoile
  (fourgons 0/1/2/3/4, piétons 0/2/3/4/5), spawn sur routes hors
  vue, séparation physique (distance d'arrêt, recul si trop
  proche, jamais collés au joueur), despawn seulement loin ou
  hors vue. Barrages béton destructibles posés **uniquement sur
  route validée** (asphalte, empreinte libre, jamais devant une
  porte, un QG, une propriété, un garage ou un spawn),
  temporaires et non persistés, retrait cellule par cellule sans
  effacer le béton préexistant. Chez soi (propriété achetée / QG,
  hors contrat), caméras et alarme reconnaissent le
  propriétaire : sécurité désactivée ; une poursuite en cours
  devient recherche dehors au lieu de s'effacer à l'achat. Civils et personnages
  (Milo, Nora, Krol, Varenne, Delorme, vendeurs) en humains voxel
  animés : steering d'évitement des murs, contournement,
  couverture, panique, boiterie, saignement continu avec traces
  voxel au sol, mort en explosion de morceaux voxel.
- **Boutiques** : concessionnaire physique (5 véhicules, clés en
  main sur le parvis), armurier physique (armes, cartouches,
  explosifs) et **commerces de quartier streamés** (épicerie,
  quincaillerie, pharmacie, café, garage — un par chunk urbain,
  vitrine, auvent, enseigne, achat immédiat, kits de soin et
  snacks qui soignent) ; passants dynamiques près des commerces
  et des routes. les achats en ligne du PC ont un
  délai de livraison (90 s consommables, 240 s armes et
  améliorations) puis un colis à récupérer près du PC du QG.
  Couteau, pistolet 9 mm, revolver lourd et pistolet mitrailleur
  distincts (cadence, dégâts, chargeur, rechargement, cartouches
  en boutique). **Pas de construction en mode histoire** — elle
  reste en sandbox et dans le créateur. Retour au menu = vrai
  menu ; après une fuite on peut rester sur place en libre.
- **Persistance, réparation et reset** : cash, inventaire,
  améliorations, mails et contrats sauvegardés ; dégâts du QG et
  de la ville conservés en delta par briques modifiées. Pause
  campagne et onglet PC Propriétés : **Dégager les barrages**
  (gratuit), **Réparer la propriété** (800 €, zone ciblée,
  confirmation), **Réinitialiser la map** (ville, QG actuel ou
  ville + tous les QG, confirmation explicite : cash,
  propriétés, contrats, trophées, inventaire et munitions
  conservés ; dégâts, véhicules et butins du périmètre perdus,
  véhicules du concessionnaire achetés réapparaissent, respawn
  sûr). Le reset efface aussi les deltas d'avant le monde
  unifié (ancien fichier racine Documents et archives
  `.migrated`) : aucun ravage ne ressuscite au rechargement.

## Fonctionnalités (V1)

- **Mode histoire** : 3 missions de vol d'œuvres (3/4/5 tableaux,
  alarmes filaires, 3/6/10 caméras, fuite par le bateau du hangar à
  bateaux), lever du soleil, fin d'après-midi puis nuit de gala.
  6 tableaux de mission (poste de garde, atelier de course, tente de
  réception, boîte de nuit, sauna, chambre principale) et 14 petits
  butins bonus cachés (pièces secrètes, annexes).
- **Mode sandbox** : tout est débloqué dès le départ, avec plusieurs
  emplacements de sauvegarde pour reprendre sa destruction plus tard.
- **Destruction voxel fine** : domaine creux de 1920 × 1536 m
  (19200 × 192 × 15360 voxels de 0,1 m, sous-sol inclus) ; presque
  tout peut être cassé, creusé
  ou soufflé, du mobilier au bateau. Les 3 bonbonnes de propane du
  débarras explosent au feu ou aux dégâts, en chaîne possible.
- **Villa Côtière** : garage principal 2 étages (4 voitures,
  passerelle vers le hall), pièce secrète derrière le chariot à
  outils, hall (sculpture dragon, globe), résidence
  3 niveaux (cuisine et garde-manger, bar, sauna, bureau, salon 3 TV, chambre principale),
  **aile est neuve** (56 × 18 m au total : bibliothèque, véranda,
  hall, salon de thé, deux chambres, suite avec balcon, cave et
  atelier au sous-sol, escaliers empilés avec garde-corps),
  aile ado en désordre avec bain à remous, salle cinéma secrète
  (crédits à l'écran), circuit privé arrière, piscines dont une
  vide, front de mer et hangar à bateaux, garage-atelier (voiture de
  course sans roues), maison d'amis, jardin d'hiver, poste de garde,
  kiosque, tente de réception, petite boîte de nuit, parc de
  10 véhicules terrestres conduisibles et destructibles voxel par
  voxel (voiture de course sans roues et bateau en props).
  Composition respirante : cour dégagée, zones distinctes, pas de
  surcharge. Génération **par phases strictes** : 1 murs,
  coques et ouvertures, 2 escaliers et trémies, 3 meubles hors
  circulation, 4 véhicules et bateaux, 5 objets à voler en
  modèles 3D. Chaque phase est validée avant la suivante
  (portes libres, volées/paliers/hauteur libre, BFS pièces,
  spawns véhicules hors murs et bateaux dans l'eau, butins
  supportés et atteignables au prompt) ; violation nommée au
  menu dev avec le journal de génération.
  Escaliers validés par échantillonnage réel de chaque volée
  (support monotone, contremarche ≤ 0,55 m, hauteur libre
  capsule 1,8 m y compris au droit des cloisons traversées) ;
  battants de porte ouverts seulement sur sol supporté et hors
  emprise d'escalier, encadrement et seuil vérifiés.
  Rendu initial : capacité d'atlas fondée sur le slot maximal
  résident (slots creux après compaction/éviction), upload de
  la zone proche terminé avant le spawn, dirty conservé en cas
  d'échec — les bâtiments proches sont visibles au chargement,
  sans dégât, le lointain suit en arrière-plan.
- **Ciel réaliste** : dégradé atmosphérique selon l'heure, soleil bas
  doré au lever du jour, diffusion de Mie, nuages doux en deux
  couches qui dérivent, cirrus, étoiles fines et lune la nuit,
  brume de mer fondue dans le fog. Coût borné par palier qualité.
- **Menu dev** : compteur FPS (instantané, moyen, pire frame, temps
  GPU), palier qualité et distance de vue, résolution de rendu,
  particules/gravats, position ; interrupteurs FPS, palier forcé,
  outils débloqués, heure de lumière, recharger la map. Fermé par
  défaut, réglages persistés, depuis la pause et le menu principal.
- **Portes qu'on peut ouvrir** : 28 portes (complexe, annexes,
  pièces secrètes) s'ouvrent et se ferment en visant le battant de
  près : le bouton d'action devient OUVRIR/FERMER, le battant pivote
  puis se plaque au mur, collision réelle ouverte comme fermée. Une
  porte détruite reste détruite. Dans le créateur, on peut aussi
  placer ses propres portes.
- **Feu** : les matériaux inflammables prennent feu et la flamme se propage.
- **Effondrements en morceaux** : ce qui n'est plus soutenu tombe en corps rigides voxel entiers (disque découpé dans un mur, toit après piliers cassés, pan de mur) qui tournent, se posent entiers dans la grille ou se fracturent en sous-morceaux si la chute est très haute ; les petits débris rebondissent puis restent en tas de gravats au sol (dégageables à la masse), au lieu de disparaître. Un voxel non brûlé garde la texture de son matériau d'origine pendant la chute et une fois posé (brique, bois, béton, marbre...) ; seul ce qui a brûlé devient cendre.
- **Caméras et alarmes** : se faire repérer déclenche l'alarme ; pas
  d'ennemis, juste le chrono et la discrétion.
- **Audio 100 % procédural** : casse, explosion, roquette, torche, alarme
  et boucle musicale calme sont synthétisés en code (AVAudioEngine).
- **Butins 3D + génération par phases** : voir section dédiée en fin de README.
- **Créateur de map** : jusqu'à 12 maps du joueur, depuis un terrain
  vide délimité de 36 × 32 m (sol quadrillé façon plan, haie
  périmétrale) ou une copie complète de la Villa Côtière. Édition en vol libre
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
  « VMM1 » (métadonnées JSON + grille creuse « VMW2 ») dans
  `Documents/Maps/` ; renommer, dupliquer, supprimer (avec
  confirmation) depuis la liste des maps. Les sauvegardes sandbox et
  la progression histoire ne sont pas touchées.

## Outils

Cinq outils en main, modèles voxel détaillés dans la palette
« Plan de casse » (acier, encre, papier, orange sécurité), tous
dans la même enveloppe à l'écran (0,30 × 0,44 en unités locales)
et animés en un seul groupe rigide en espace caméra : changer
d'outil ne change ni la taille ni la place dans le HUD.

- **Masse** : manche droit à anneaux orange, tête massive à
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
- **Véhicules** : approcher une voiture affiche « Conduire » ; joystick
  = direction, boutons Gaz / Frein (marche arrière) et Frein à main,
  caméra première personne obligatoire dans l'habitacle (volant,
  tableau de bord, capot, regard libre tactile). Aucun mur visible
  n'est indestructible : métal/or/émeraude cèdent au chalumeau, aux
  explosifs et en véhicule à haute vitesse ou en impacts répétés.
  Foncer dans un mur détruit les voxels du
  mur selon la vitesse et écrase la carrosserie voxel par voxel ;
  vitres, roues et moteur endommagés affectent la conduite, un
  véhicule en feu explose. Fuite de mission possible en véhicule par
  le portail d'entrée.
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
- **Stockage voxel creux** : emprise logique 19200 × 192 × 15360
  voxels de 0,1 m (1920 × 19,2 × 1536 m), index de briques 16³
  (1200 × 12 × 960 = 13 824 000 entrées, code combiné UInt16
  ~26,4 Mio CPU + ~26,4 Mio GPU, hashes pristine 16 bits
  ~26,4 Mio, budget monde pire cas ~138 Mio). Brique vide = zéro RAM, brique sentinelle
  (sol, routes, sous-sol uniforme) = une recette, brique allouée
  = 4 Kio CPU + 4 Kio dans l'atlas GPU. Plafond dur de 6 000
  briques allouées, refus propre au-delà, compteur dans le menu
  dev. Décor périphérique analytique non destructible : mer
  continue, collines lointaines, horizon fondu dans la brume.
  Échelle : joueur 1,8 m, portes 0,9 × 2,2 m, plafonds 3,0 m,
  voitures 4,5 × 1,8 m, camionnette 5,3 × 2,1 m.
- **DDA par briques** : le shader saute les briques vides de
  1,6 m et, en O(1), l'air au-dessus des sentinelles de sol
  (herbe, routes, sable) comme leurs couches homogènes ; une
  seule lecture d'index par brique traversée, LOD ombre/AO/
  texture au-delà de 28–30 m. Distance de vue, fog, ombres et
  résolution de rendu (objectif X1,60 sur iPhone) s'adaptent au
  temps GPU mesuré, avec hystérésis anti-oscillation.
- **Compaction** : toute brique allouée à couches horizontales
  uniformes redevient une recette sentinelle sans changer un
  voxel ; au plafond, la destruction garde la priorité sur les
  dépôts de gravats.
- **Uploads par brique** : seules les briques sales (4 Kio,
  budgétées par frame) et les entrées d'index modifiées
  (2 octets par brique) sont ré-uploadées ; l'atlas grandit et
  rétrécit par copie GPU, sans ré-upload complet.
- **Physique simplifiée** : effondrement localisé avec bitset
  creux par brique visitée, débris et feu côté CPU.
- **Sauvegardes** : format creux « VMW2 » (recettes + briques).
  Les anciennes sauvegardes denses sont migrées automatiquement
  dans le stockage creux, sol relevé au nouveau niveau.
- **Maps du joueur** (`MapEditor.swift`) : même stockage creux,
  terrain vide délimité ou copie du domaine, fichier « VMM1 »
  (métadonnées JSON + grille « VMW2 », anciennes maps migrées).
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
- **Bateaux** : conduisibles aux pontons du monde ouvert ; pas de police nautique ni de marche sur le pont sans conduire.
- **Physique simplifiée** : effondrements et débris sont approximatifs,
  pas une simulation rigide complète.
- **Non testé pour l'App Store** : la V1 est distribuée en IPA non
  signée à signer soi-même ; la soumission App Store viendra plus tard.

## Roadmap

- Plus de cartes et de missions (maison, entrepôt, bureau...), et
  partage des maps du créateur entre joueurs.
- Véhicules et bateaux dans le créateur de map.
- Plus d'outils (explosifs variés, câble, extincteur...).
- Optimisations de rendu et de physique selon les retours sur appareil
  réel (la grande carte reste à valider en fluidité sur iPhone 13 et
  iPad 9).
- Distribution App Store quand le jeu sera assez stable.

## Licence

MIT — voir [LICENSE](LICENSE).


## Stockage utilisateur, Game Center, réparation par chunk

- **Stockage visible** : tout vit dans
  `Documents/VoxelMouche/` (`Sauvegardes/`, `Maps/`, `Cache/`,
  `Exports/`), visible dans l'app Fichiers. Les anciens fichiers
  à la racine de Documents sont migrés par copie au premier
  lancement, jamais supprimés avant que la copie existe. Taille
  affichée au PC (Propriétés) et au menu dev.
- **Export / import `.vmsave`** (pause ou PC Propriétés) :
  conteneur versionné VMS1 (manifeste JSON + entrées avec somme
  de contrôle) contenant campagne, deltas de chunks, sauvegardes
  sandbox et maps du créateur. Import validé en entier avant la
  moindre écriture, sauvegarde de secours automatique de l'état
  actuel, écritures atomiques, retour arrière si échec.
- **Cache disque** : hashes pristine et cache pristine VMPC1
  écrits en arrière-plan après le premier spawn (snapshot CoW).
  Les chargements suivants lisent les hashes au lieu de les
  recalculer, et la réparation par chunk lit le cache au lieu
  de régénérer la ville. Effaçable depuis le PC, sauvegardes
  intactes.
- **Réparation par chunk** (pause ou PC Propriétés) : inventaire
  des chunks 32×32 m réellement différents du pristine (vérifié
  par hash), réparation du chunk actuel, de la propriété/QG ou
  de tout, **25 € par chunk modifié, plafond 800 €**, débit
  après succès. Seules les briques différentes sont recopiées
  (upload ciblé), le butin déjà pris n'est pas restauré, les
  véhicules sont préservés.
- **Game Center** : authentification gracieuse au lancement et
  depuis la pause/PC, succès (contrats, actes, open world,
  secrets), classements (cash gagné, secrets, course, temps de
  contrats), sauvegarde cloud du même conteneur `.vmsave`.
  Sans capability dans le profil de signature, sans compte ou
  hors ligne, tout échoue proprement et le jeu continue.

### Configuration Game Center (à faire par le propriétaire)

Le code est prêt mais l'entitlement n'est **pas** forcé dans le
projet : un profil de signature sans la capability refuserait
l'IPA. Pour activer :

1. App Store Connect : créer l'app avec le bundle
   `com.pamplemouche.voxelmouche`, activer Game Center.
2. Créer les succès
   `com.pamplemouche.voxelmouche.achievement.contract-c01` à
   `contract-c05`, `open-world`, `act-1`, `act-2`, `act-3`,
   `secrets`.
3. Créer les classements
   `com.pamplemouche.voxelmouche.leaderboard.cash`, `secrets`,
   `race`, `contract-c01` à `contract-c05` (temps en
   centièmes, plus bas = meilleur pour course et contrats).
4. Activer la capability Game Center sur l'App ID, régénérer le
   profil, et ajouter l'entitlement
   `com.apple.developer.game-center = true` à la signature.

## Butins 3D et génération par phases

- **Vrais modèles 3D voxel des trucs à voler** : tableau encadré
  sur chevalet, pile de lingots, disque dur avec connecteur et
  voyant, caisse cerclée étiquetée, trophée sur socle, dossier
  de preuves, clé dorée, baie serveur à voyants, coffret de
  réserve scellé, sculpture, bouteilles, écrin de bijoux,
  console, coffret secret. Chaque modèle est posé à son
  emplacement logique (bureau, coffre, chambre forte, rayonnage,
  banque, atelier…), orienté, avec un liseré Plan de casse au
  sol ; les objectifs gardent le faisceau cyan. Ramassage par
  prompt « Prendre — nom (valeur €) » à pied, plus de ramassage
  automatique en passant. Sauvegarde inchangée : le nom reste
  l'identité persistée, type et orientation sont des champs
  optionnels des maps du créateur (anciennes maps relues).
- **Génération par phases strictes, carte de référence exacte** :
  la map suit le plan fourni (1280 × 1024 m à l'échelle ×1,5,
  soit 1920 × 1536 m : villa sur île au centre de la baie,
  Hangar Côtier nord-ouest, Villa du Cap du Phare nord, Docks
  de l'Anse sud-ouest, Zone des Ateliers et casse auto sud,
  Circuit de course sud-est, Centre-Ville et Front de Mer est,
  ponts et chenaux navigables). Chaque builder — villa,
  contrats, open world, chunks streamés — passe par le même
  moteur de phases, dans cet ordre et jamais dans un autre :
  **1 murs** (coques, dalles, ouvertures, portes/fenêtres),
  **2 escaliers** (volées, trémies, garde-corps, paliers),
  **3 meubles** (intérieur et props hors circulation),
  **4 véhicules et bateaux** (spawns dégagés, bateaux dans
  l'eau), **5 objets à voler** (modèles 3D aux emplacements
  logiques). Les escaliers déclarés, véhicules et butins
  enregistrés pendant une phase antérieure sont mis en file
  avec l'offset de leur quartier et matérialisés seulement à
  leur phase. Chaque transition valide la phase qui se
  termine : portes déclarées libres, échantillonnage réel des
  volées (support, contremarche, hauteur libre), BFS des
  pièces villa, circulation revérifiée après les meubles,
  spawns véhicules hors murs/eau selon le type, butins non
  encastrés, supportés et atteignables au prompt. Toute
  violation est nommée et visible au menu dev, avec le
  journal de génération (phase et compteurs réels).
- **Éditeur dev retiré, restauration automatique** : il n'y a
  plus d'éditeur d'agencement, de grille fixe, de map vide ni
  d'extraction. Si un appareil porte encore l'ancien état
  « map vide », le premier lancement restaure automatiquement
  la map sauvegardée avant effacement — fichiers map seulement
  (deltas, chunks, sandbox), progression, cash, propriétés
  actuels et maps du créateur intacts — ou revient à la map
  officielle pristine si la sauvegarde est absente ou
  illisible. Les clés legacy sont ensuite effacées : le
  lancement suivant est un no-op.
- **Plafond briques génération (builderVersion 35)** : la ville
  entière ne tient pas résidente sous 6 000 briques ; pendant la
  génération, les quartiers finis partent en snapshot RLE par
  lots (lecture à travers le snapshot, restauration à l'approche)
  au lieu d'être tronqués par les refus. Résidence finale bornée
  à 5 600 briques pour la marge de destruction. Files
  véhicules/butins matérialisées à la fermeture (elles étaient
  vidées avant), caméras/propane translatés à l'enregistrement.
  Harness CI : refus plafond = 0 et marge en échec dur.
- **Map cassée corrigée (builderVersion 34)** : la villa open
  world était construite à l'origine au lieu de l'île (le reset
  du builder imbriqué effaçait l'offset du quartier), la phase
  parente était avancée par la sous-génération villa, le raycast
  des outils était clampé à x/z = 1000 m et la fenêtre de
  simulation démarrait au nord-ouest. Offset préservé au reset
  imbriqué, pile de générations avec restauration de phase,
  registres en coordonnées monde sans double translation,
  validation positive de présence d'architecture, raycast borné
  aux dimensions réelles et fenêtre centrée sur le spawn. Un
  harness runtime headless (`scripts/verify_runtime_harness.swift`)
  exécute la vraie génération open world en CI avant la
  compilation : présence villa/districts aux coordonnées finales,
  entités sur l'île, raycast et destruction masse/explosif à
  l'île et dans l'est. L'index GPU des briques lointaines
  masquées pendant l'upload budgété reste en file et est
  republié (bâtiments lointains invisibles mais solides), et la
  restauration legacy sans sauvegarde revient réellement à la
  map pristine. Delta et progression existants conservés,
  cache pristine invalidé par la version 34.
