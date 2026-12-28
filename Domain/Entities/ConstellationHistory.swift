import Foundation

/// Historical origins of the IAU figures, cross-referenced against Ian Ridpath's
/// Stars and Planets (Princeton University Press), introduction pp. 8–9.
/// Mythological summaries describe selected classical Greek traditions.
extension Constellation {
    var historicalOrigin: String {
        switch id {
        case "Car", "Pup", "Vel":
            String(localized: "Formerly part of Argo Navis, the ship of the Argonauts. Lacaille divided the figure into three constellations.")
        case "Com":
            String(localized: "The hair of Queen Berenice II of Egypt. Caspar Vopel treated it as a separate constellation in 1536.")
        case "Ant","Cae","Cir","For","Hor","Men","Mic","Nor","Oct","Pic","Pyx","Ret","Scl","Tel":
            String(localized: "Introduced by Nicolas-Louis de Lacaille in the eighteenth century during his survey of the southern sky.")
        case "Aps","Cha","Dor","Gru","Hyi","Ind","Mus","Pav","Phe","TrA","Tuc","Vol":
            String(localized: "Part of the southern constellations charted from the voyages of Keyser and de Houtman around the turn of the seventeenth century.")
        case "Cam","Col","Cru","Mon":
            String(localized: "Introduced to early modern celestial maps by Petrus Plancius.")
        case "CVn","Lac","LMi","Lyn","Sct","Sex","Vul":
            String(localized: "Introduced by Johannes Hevelius in the seventeenth century.")
        default:
            String(localized: "A classical constellation listed in Ptolemy’s Almagest in the second century CE.")
        }
    }
    var mythology: String? {
        switch id {
        case "And": String(localized: "In Greek tradition, Andromeda was chained as a sacrifice to a sea monster and rescued by Perseus.")
        case "Per": String(localized: "Perseus defeated Medusa and rescued Andromeda in the Greek heroic tradition.")
        case "Cas": String(localized: "Cassiopeia was the queen whose boast about her beauty brought danger to her daughter Andromeda.")
        case "Cep": String(localized: "Cepheus was the king of Ethiopia in the Greek story of Andromeda and Perseus.")
        case "Cet": String(localized: "Cetus represents the sea creature sent against Andromeda in one classical tradition.")
        case "Peg": String(localized: "Pegasus is the winged horse associated with the story of Medusa and the hero Bellerophon.")
        case "Ori": String(localized: "Orion was a giant hunter in Greek stories. A scorpion is associated with his death in several versions.")
        case "Sco": String(localized: "The scorpion is linked with the death of Orion in Greek mythology.")
        case "Gem": String(localized: "The twins are Castor and Pollux, celebrated companions in Greek and Roman tradition.")
        case "Leo": String(localized: "Leo is commonly associated with the Nemean lion defeated by Heracles.")
        case "Her": String(localized: "The constellation is identified with Heracles, the hero of the twelve labors.")
        case "Lyr": String(localized: "The lyre is associated with Orpheus, the legendary musician.")
        case "Oph": String(localized: "The serpent bearer is often identified with Asclepius, the healer of Greek mythology.")
        case "Ser": String(localized: "The serpent held by the healer Asclepius is represented in two separate regions of the modern sky.")
        case "Tau": String(localized: "The bull is associated with several ancient traditions, including Zeus and Europa.")
        case "UMa","UMi": String(localized: "Greek stories connect the bears with Callisto and her son Arcas.")
        case "CrB": String(localized: "The northern crown is traditionally linked with Ariadne and Dionysus.")
        case "Ari": String(localized: "The ram is associated with the Golden Fleece sought by Jason and the Argonauts.")
        case "Aql": String(localized: "The eagle is traditionally associated with Zeus.")
        case "Cnc": String(localized: "The crab figures in the story of Heracles fighting the Hydra.")
        case "Hya": String(localized: "The water serpent is linked with the many-headed Hydra in the labors of Heracles.")
        default: nil
        }
    }
}
