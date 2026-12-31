// KIEinstellungen.swift – Einstellungen › KI: Schalter, Dienst, Schlüssel, Modell, „Nicht für KI“
// Kontext: Benutzerkontext, UI. Speichert sofort (KIModell). Beim ersten Einschalten und nach jeder neuen Adresse
// erklärt ein Hinweis, was hinausgeht; ohne Bestätigung baut Chronos keine Verbindung auf (Design Q11).

import ChronosKern
import SwiftUI

struct KIEinstellungen: View {
    @ObservedObject var ki: KIModell
    @StateObject private var hinweis = Lokal<Bool>(false)
    @StateObject private var schluessel = Lokal<String>("")
    @StateObject private var adresse: Lokal<String>
    /// Zuletzt geladener Stand des Felds: Übernommen wird nur, was hier geändert wurde.
    @StateObject private var geladen: Lokal<String>
    @FocusState private var adresseFokus: Bool

    init(ki: KIModell) {
        self.ki = ki
        _adresse = StateObject(wrappedValue: Lokal(ki.k.eigeneAdresse))
        _geladen = StateObject(wrappedValue: Lokal(ki.k.eigeneAdresse))
    }

    var body: some View {
        Form {
            Section {
                Toggle(L("Fragen an eine KI erlauben", "Allow questions to an AI"), isOn: Binding(
                    get: { ki.k.eingeschaltet },
                    set: { an in
                        if !an { ki.k.eingeschaltet = false } else if ki.k.bestaetigteAdresse == ki.k.adresse?.basis { ki.k.eingeschaltet = true } else { hinweis.v = true }
                    }))
                    .disabled(ki.k.adresse == nil && !ki.k.eingeschaltet)
                if ki.k.eingeschaltet, !ki.k.darfVerbinden {
                    HStack {
                        Label {
                            Text(ki.k.adresse == nil ? L("Trage unten eine gültige Adresse ein.", "Enter a valid address below.") : L("Neue Adresse, noch nicht bestätigt. Es geht nichts hinaus.", "New address, not confirmed yet. Nothing is sent."))
                        } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                        Spacer()
                        if ki.k.adresse != nil { Button(L("Bestätigen …", "Confirm …")) { hinweis.v = true } }
                    }
                } else if ki.k.darfVerbinden, ki.k.modell.isEmpty {
                    Label(L("Wähle unten ein Modell, dann erscheint die Ansicht «KI fragen».", "Choose a model below, then the “Ask AI” view appears."), systemImage: "arrow.down.circle")
                }
            } footer: {
                fusstext(L("Du stellst Fragen zu deinen Aufnahmen, die KI sucht darin und antwortet mit Belegen. Dafür gehen Textauszüge an den Dienst unten, nie Bilder. Ausgeschaltet baut Chronos keine Verbindung auf.", "You ask questions about your recordings, the AI searches them and answers with sources. For this, text excerpts go to the service below, never images. When turned off, Chronos makes no connection."))
            }
            dienst
            Section {
                AppListe(apps: $ki.k.gesperrteApps, prompt: L("Sperren", "Block"), hoehe: 90)
            } header: { Text(L("Nicht für KI: Apps", "Not for AI: Apps")) } footer: {
                fusstext(L("Chronos nimmt diese Apps weiter auf, gibt ihren Text aber nicht an die KI. Es zählt das vorderste Fenster: Ist eine gesperrte App daneben sichtbar, kann ihr Text mit hinausgehen. Für wirklich Vertrauliches ist «Ausnahmen» sicherer, dort wird gar nicht erst aufgenommen.", "Chronos keeps recording these apps but does not give their text to the AI. The frontmost window counts: if a blocked app is visible next to it, its text can still be sent. For truly confidential content, “Exclusions” is safer because nothing is recorded there."))
            }
            Section {
                TitelListe(titel: $ki.k.gesperrteTitel)
            } header: { Text(L("Nicht für KI: Fenstertitel", "Not for AI: Window Titles")) } footer: {
                fusstext(L("Beide Listen gelten auch für ältere Aufnahmen. Dazu schwärzt Chronos IBAN, Karten- und AHV-Nummern, Schlüssel, Passwörter und Einmalcodes, die als solche erkennbar sind. Das ist eine Hilfe, keine Garantie. Deine Frage selbst geht so hinaus, wie du sie schreibst.", "Both lists also apply to older recordings. Chronos also redacts IBANs, card and AHV numbers, keys, passwords and one-time codes that are recognizable as such. This helps but is no guarantee. Your question itself is sent as you write it."))
            }
        }
        .formStyle(.grouped)
        .alert(L("Textauszüge an \(ki.k.adresse?.host ?? "–") senden?", "Send text excerpts to \(ki.k.adresse?.host ?? "–")?"), isPresented: $hinweis.v) {
            Button(L("Einschalten", "Turn On")) { ki.einschalten() }
            Button(L("Abbrechen", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("Stellst du eine Frage, sucht die KI selbst in deinen Aufnahmen. Dabei gehen ohne weitere Rückfrage hinaus: deine Frage, erkannter Text, Fenstertitel, App-Namen und Zeiten. Bilder nie. Darunter können Mails, Chats und Kundendaten sein. Was gesendet wurde, steht unter jeder Antwort.", "When you ask a question, the AI searches your recordings itself. This sends, without asking again: your question, recognized text, window titles, app names and times. Never images. This can include mail, chats and customer data. Each answer lists what was sent."))
        }
        .onAppear { adresse.v = ki.k.eigeneAdresse; geladen.v = ki.k.eigeneAdresse }
        .onDisappear(perform: adresseUebernehmen)
    }

    func fusstext(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(.secondary) }

    // MARK: Dienst

    var dienst: some View {
        Section {
            Picker(L("Dienst", "Service"), selection: Binding(get: { ki.k.vorlage }, set: { v in
                ki.k.vorlage = v
                schluessel.v = ""
                adresseGeaendert()
            })) {
                Text("Langdock").tag(KIVorlage.langdock)
                Text("Anthropic").tag(KIVorlage.anthropic)
                Text("OpenAI").tag(KIVorlage.openai)
                Text(L("Eigene Adresse", "Custom address")).tag(KIVorlage.eigene)
            }
            if ki.k.vorlage == .eigene {
                Picker(L("Schnittstelle", "Interface"), selection: $ki.k.eigeneSchnittstelle) {
                    Text(L("OpenAI-kompatibel", "OpenAI-compatible")).tag(Schnittstelle.openai)
                    Text("Anthropic").tag(Schnittstelle.anthropic)
                }
                TextField(L("Adresse", "Address"), text: $adresse.v, prompt: Text(verbatim: "https://…/v1"))
                    .focused($adresseFokus)
                    .onSubmit(adresseUebernehmen)
                    .onChange(of: adresseFokus) { _, an in if !an { adresseUebernehmen() } }
                if let f = adressFehler { Text(f).font(.caption).foregroundStyle(.red) }
            } else {
                LabeledContent(L("Adresse", "Address")) { Text(verbatim: ki.k.adressText).textSelection(.enabled) }
            }
            LabeledContent(L("API-Schlüssel", "API key")) {
                if ki.schluesselDa {
                    HStack {
                        Label(L("Im Schlüsselbund gespeichert", "Saved in the keychain"), systemImage: "key.fill")
                        Button(L("Entfernen", "Remove"), action: ki.schluesselEntfernen)
                    }
                } else {
                    HStack {
                        SecureField("", text: $schluessel.v, prompt: Text(ki.k.vorlage == .eigene ? L("Leer lassen, wenn keiner nötig ist", "Leave empty if none is needed") : L("Schlüssel einfügen", "Paste key")))
                            .labelsHidden().onSubmit(schluesselSichern)
                        Button(L("Sichern", "Save"), action: schluesselSichern).disabled(schluessel.v.isEmpty || ki.k.adresse == nil)
                    }
                }
            }
            LabeledContent(L("Modell", "Model")) {
                HStack {
                    TextField("", text: $ki.k.modell, prompt: Text(L("Name des Modells", "Model name"))).labelsHidden()
                    Menu(L("Wählen", "Choose")) {
                        ForEach(ki.modelle, id: \.self) { m in Button(m) { ki.k.modell = m } }
                    }
                    .fixedSize()
                    .disabled(ki.modelle.isEmpty)
                }
                .disabled(ki.k.adresse == nil)
            }
            HStack {
                Button(L("Verbindung testen", "Test Connection"), action: ki.testen).disabled(!ki.k.darfVerbinden || ki.test == .laeuft)
                switch ki.test {
                case .keiner: Text(ki.k.darfVerbinden ? L("Holt nur die Liste der Modelle.", "Only fetches the list of models.") : L("Zuerst oben einschalten.", "Turn on above first.")).foregroundStyle(.secondary)
                case .laeuft: ProgressView().controlSize(.small)
                case let .ok(n):
                    Label(n == 1 ? L("Verbindung steht, 1 Modell", "Connected, 1 model") : L("Verbindung steht, \(n) Modelle", "Connected, \(n) models"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case let .fehler(t): Text(t).foregroundStyle(.red)
                }
            }
            .font(.callout)
            if let t = ki.meldung { Text(t).font(.caption).foregroundStyle(.red) }
        } header: { Text(L("KI-Dienst", "AI Service")) } footer: {
            fusstext(L("Was der Dienst mit dem Text macht (Speicherung, Standort, Training), regelt dein Vertrag mit ihm. Eigene Adressen brauchen https, ausser auf diesem Mac (localhost). Das Modell muss Werkzeuge (Function Calling) beherrschen.", "What the service does with the text (storage, location, training) is governed by your contract with it. Custom addresses need https, except on this Mac (localhost). The model must support tools (function calling)."))
        }
    }

    var adressFehler: String? {
        guard !adresse.v.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        do { _ = try KIAdresse(adresse.v); return nil } catch KIAdresse.Fehler.unverschluesselt {
            return L("Nur https: Ohne Verschlüsselung könnte der Text unterwegs mitgelesen werden.", "https only: without encryption, the text could be read in transit.")
        } catch { return adresseFokus ? nil : L("Das ist keine gültige Adresse, z. B. https://ki.example.ch/v1", "This is not a valid address, e.g. https://ai.example.com/v1") }
    }

    func adresseUebernehmen() {
        guard ki.k.vorlage == .eigene, adresse.v != geladen.v else { return }
        geladen.v = adresse.v
        ki.k.eigeneAdresse = adresse.v
        schluessel.v = ""
        adresseGeaendert()
    }

    /// Eingeschaltet und neue Adresse: gleich nachfragen. Bis dahin geht nichts hinaus.
    func adresseGeaendert() {
        if ki.k.eingeschaltet, ki.k.adresse != nil, !ki.k.darfVerbinden { hinweis.v = true }
    }

    func schluesselSichern() {
        guard !schluessel.v.isEmpty, ki.schluesselSichern(schluessel.v) else { return }
        schluessel.v = ""
        if ki.k.darfVerbinden { ki.testen() }
    }
}
