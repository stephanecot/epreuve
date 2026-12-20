# Épreuve

Application macOS pour voir exactement ce qui sortira de l'imprimante avant d'imprimer un PDF ou une image.

*A native macOS app that shows exactly what your printer will output. The interface is in French.*

![Aperçu recto verso d'un document](docs/apercu.png)

## Ce qu'elle fait

- **Aperçu fidèle** : feuilles, marges de l'imprimante, orientation, échelle, noir et blanc.
- **Recto verso**, relié comme un livre ou un calepin. Si l'imprimante ne retourne pas le papier, un guide illustré montre comment remettre la pile, avec un essai avant de tout imprimer.
- **Choix des pages** : une case à cocher par page, ou une plage comme `1-4, 7`.
- **Ordre des pages** : glisse une miniature pour changer sa place.
- **Doubles pages** : les planches d'un livret peuvent être séparées en pages.
- **Plusieurs pages par feuille**, de 2 à 9.
- **Affiche** : une grande page répartie sur plusieurs feuilles à assembler, à sa taille réelle ou agrandie.
- **Plusieurs fichiers** PDF et images (JPEG, PNG, HEIC, TIFF) réunis en une impression.
- **Simulation sans papier** : le résultat est enregistré dans un PDF.

| Recto verso manuel | Affiche sur plusieurs feuilles |
| --- | --- |
| ![Guide pour retourner la pile](docs/recto-verso.png) | ![Découpage d'une affiche](docs/affiche.png) |

## Installer

Il faut macOS 15 ou plus récent, sur un Mac Apple Silicon ou Intel.

1. Télécharge `Epreuve.zip` depuis la [dernière version](https://github.com/stephanecot/epreuve/releases/latest).
2. Décompresse-le et glisse `Epreuve.app` dans Applications.
3. L'application n'est pas notariée par Apple, donc macOS bloque la première ouverture. Va dans Réglages Système > Confidentialité et sécurité, puis clique sur « Ouvrir quand même ».

Tu peux aussi la compiler toi-même, comme ci-dessous.

## Compatibilité

Épreuve utilise les imprimantes installées dans macOS. Elle lit les papiers, la couleur, la qualité et le recto verso dans leur pilote. L'impression réelle n'a été essayée que sur une HP Smart Tank 5100 ; les autres pilotes ont été testés sans papier. Commence par une page sur une nouvelle imprimante.

## Compiler

Il faut Xcode 16 ou plus récent.

```bash
git clone https://github.com/stephanecot/epreuve.git
cd epreuve
xcodebuild -project Epreuve.xcodeproj -scheme Epreuve -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Epreuve.app
```

## Tester

Les tests n'impriment jamais : ils passent par un PDF.

```bash
xcodebuild -project Epreuve.xcodeproj -scheme Epreuve -destination 'platform=macOS' -derivedDataPath build test
```

`testPrintedOutputMatchesPreview` compare l'aperçu et la sortie d'impression. Pour essayer un vrai document, ajoute `TEST_RUNNER_EPREUVE_PDF=/chemin/fichier.pdf` devant la commande.

## Le code

L'aperçu et l'impression utilisent la même fonction de dessin, `SheetRenderer.draw`.

- `Layout.swift` : mise en page (échelle, marges, pages par feuille, recto verso, affiche)
- `SheetRenderer.swift` : dessin des feuilles
- `SourceFile.swift` : ouverture des PDF et des images, réunion de plusieurs fichiers
- `PrinterService.swift` : imprimantes, papiers, zones imprimables
- `PrinterDriver.swift` : capacités lues dans le pilote, trajet du papier
- `PrintJob.swift` : envoi au système d'impression ou vers un PDF
- `FlipGuide.swift` et `Calibration.swift` : recto verso manuel

## Licence

[MIT](LICENSE)
