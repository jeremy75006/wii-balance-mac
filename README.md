# Balance

Pèse-personne pour Mac avec une Wii Balance Board : pesée automatique, courbes d'évolution, équilibre gauche/droite. Essayé avec une vraie planche sur macOS 27 (Apple Silicon).

## Installer

    ./construire.sh && open Balance.app

Puis « Appairer la planche » et bouton rouge SYNC, sous le cache des piles.

## Garmin Connect

« Connecter Garmin… », puis connexion sur la page de Garmin. Chaque nouvelle pesée part ensuite toute seule ; un bouton envoie aussi les mesures précédentes.

- L'app dépose un fichier FIT dans la page d'import de Garmin Connect, dans sa propre vue web. Elle ne lit ni ne garde l'e-mail et le mot de passe ; la session reste dans les cookies de l'app, effacés par « Déconnecter ».
- Une mesure n'est notée comme envoyée (`garmin.json`, à côté des mesures) que si Garmin confirme. Sinon elle attend et repart plus tard.
- Supprimer une mesure dans Balance ne la supprime pas chez Garmin.
- Garmin n'offre pas d'accès officiel pour écrire un poids à titre personnel : si sa page change, l'envoi s'arrête et l'app le dit.
- Essai contre un faux serveur local : `./tests/envoi.sh`

## Détails

- Mesures : `~/Library/Application Support/Balance/mesures.csv` (date ; poids en kg).
- Essai sans planche, avec des mesures inventées et séparées : `./Balance.app/Contents/MacOS/Balance --demo`
- Reconstruire et tester : `./construire.sh` (outils en ligne de commande d'Apple, Xcode inutile). macOS peut redemander l'accès au Bluetooth ensuite.

`src/Core.swift` : calculs, pesée, fichier. `src/Board.swift` : lecture de la planche (IOKit HID). `src/Pairing.m` : appairage SYNC, par des fonctions internes de macOS qui peuvent changer avec une mise à jour. `src/Fit.swift` : fichier FIT et suivi des envois. `src/Garmin.swift` : envoi à Garmin Connect. `src/App.swift` : fenêtre.
Protocole : https://wiibrew.org/wiki/Wii_Balance_Board
