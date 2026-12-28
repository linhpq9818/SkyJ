# SkyExplorer bright-stars-1

77 individual stellar records, selected for an initial all-sky development catalog. The JSON is an original tabulation of astronomical facts (identifiers, coordinates, visual magnitudes, classifications). No third-party prose, catalog files, maps, artwork or software are distributed. Coordinate conversion from sexagesimal to decimal degrees is performed using the standard unit conversion. This factual subset is not a completeness-limited survey.

## Sources and attribution

- The Hipparcos and Tycho Catalogues (ESA, 1997), and the Bright Star Catalogue, Hoffleit & Warren, fifth revised edition (1991). Individual HIP identifiers, J2000 positions, visual magnitudes and spectral types checked against the published [50 bright-star reference table](https://rwoconne.github.io/rwoclass/astr1230/table-of-brightest-stars-Cosmobrain.html), attributed to Eduardo Soares. Diphda's declination corrected using V/53A.
- Ochsenbein et al., Catalogue of the Brightest Stars, 1988, CDS [V/53A](https://cdsarc.cds.unistra.fr/viz-bin/ReadMe/V/53A?format=html&tex=true). Additional individual HR records cross-checked using the [published table](https://astronomie.univ-lille.fr/fileadmin/user_upload/astronomie/documents/ateliers/28135_stars.pdf). HR numbers identify source records, not row numbers.
- [BSC5 reference](https://www-kpno.kpno.noirlab.edu/Info/Caches/Catalogs/BSC5/bsc5.html), [Big Dipper stellar measurements](https://atlas.starparty.ca/asterisms/big-dipper), [Cassiopeia stellar measurements](https://astronomy.stackexchange.com/questions/20906/stars-in-constellation-patterns-by-catalogue-number), [Orion measurements from SIMBAD](https://arcosmos.space/constellations/orion), and [FK6 reference for Imai](https://wwwadd.zah.uni-heidelberg.de/publikationen/vhd/vhd035/fulltext/vhd035.pdf#page=100) with [visual magnitude and classification](https://www.star-facts.com/imai/).

The bundle contains only individual factual measurements and names, independently tabulated and attributed above. The referenced publications may retain copyright in their text, layout, compilation and other materials. No license to those works is claimed. For a larger imported catalog, choose a dataset with an explicit redistribution license, retain its license and citation, and validate its schema and epoch before integration.

Magnitudes are representative Johnson V where available. Variable and multiple stars have catalog-dependent values, and a single record may represent an unresolved component. Spectral types are optional and used for approximate display colors. Source precision and naming conventions vary. Proper motion, parallax and variability are not supplied in this first catalog. All coordinates use J2000 (FK5/ICRS approximation).

The four line patterns (Orion's main figure, Big Dipper, Cassiopeia W, Southern Cross) are original connections between known named stars. They describe traditional asterisms rather than official IAU boundary polygons.

## Phase 3 and larger-catalog import

Phase 3 used the 77 archived factual records in stars.json. The developer subsequently downloaded the full HYG v4.1 source. The active application bundles stars.sqlite containing all 119,625 stellar records, excluding Sol. The archived JSON remains in the repository. Optional metadata absent from the source is represented as unavailable in the app.

The development-only importer in Tools/import_hyg.py accepts a locally acquired HYG v4.1 CSV or CSV.gz and creates a read-only SQLite catalog with attribution, input SHA-256, epoch, license and source URL embedded in its metadata. HYG is maintained by David Nash/Astronexus and the v4.1 source is distributed under CC BY-SA 4.0. The source documents RA in hours, declination in degrees, J2000 epoch/equinox, apparent visual magnitude, B-V index and distance in parsecs. The importer converts RA to degrees, computes unit J2000 vectors, excludes the Sun, preserves distinct HYG records and multiple-star identifiers, and stores proper motion in milliarcseconds per year. Missing or dubious distance values at or above 100000 parsecs are stored as NULL. HYG source names may include the maintainers’ unofficial secondary-component names.

- [HYG source](https://codeberg.org/astronexus/hyg)
- [Archived field documentation](https://github.com/astronexus/HYG-Database/blob/main/hyg/README.md)
- [License](https://github.com/astronexus/HYG-Database/blob/main/LICENSE)

HYG is a J2000 catalog approximation for the mean FK5 frame used by the Phase 2 engine; appropriate source-frame/proper-motion corrections remain future work. Keep the attribution and CC BY-SA license with any actual HYG-derived catalog distribution.

## Active HYG catalog license and modifications

HYG Database v4.1 by David Nash / Astronexus, licensed [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Original [CSV](https://github.com/astronexus/HYG-Database/blob/main/hyg/CURRENT/hygdata_v41.csv), SHA-256 `d9f69fd86bbf90a4e4d52b4c5c53eacfa6dfc0bfdef85bfd94f095e0bebe4ebd`. Derived SQLite dataset retains the same license. Schema 2 stores the HYG numeric identifier as its primary key and derives the text identifier. Search aliases are normalized and deduplicated; astronomical measurements are preserved. HIP 55203 was added to existing HYG 118742 (Alula Australis A, HD 98231, HR 4375), whose original HYG HIP field was blank, using the [SIMBAD cross-identifications for Xi UMa A](https://simbad.u-strasbg.fr/simbad/sim-id?Ident=ksi+UMa+A&bibdisplay=none&protocol=html). The HYG coordinates, magnitude and separate B component are unchanged. This cross-reference is also recorded in SQLite metadata.
