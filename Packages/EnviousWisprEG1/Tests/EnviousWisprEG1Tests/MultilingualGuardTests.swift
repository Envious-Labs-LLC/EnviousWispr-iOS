import CryptoKit
import EnviousWisprCore
import Foundation
import Testing

@testable import EnviousWisprEG1

private final class StubEG1Model: EG1Model {
  private let reply: @Sendable (String) -> String
  private var pending = ""

  init(reply: @escaping @Sendable (String) -> String) {
    self.reply = reply
  }

  func start(system: String, user: String, maxTokens: Int) -> Bool {
    if user.contains(EG1Engine.testText) {
      pending = "Um, so we will meet on Tuesday to go over the budget."
    } else {
      pending = reply(user)
    }
    return true
  }

  func step() -> EG1Step { .stopped }

  var answer: String { pending }
}

struct MultilingualGuardTests {
  @Test func systemPromptSHA256RemainsUnchanged() {
    let digest = SHA256.hash(data: Data(EG1Prompt.system.utf8))
    #expect(
      digest.map { String(format: "%02x", $0) }.joined()
        == "7e033a50297988112b8f96014596a68a3f17268e105dbc1a1c7c7f97b62413c2")
  }

  @Test(arguments: [
    // German
    (
      "Wir treffen uns am Dienstag um zehn Uhr im kleinen Besprechungsraum.",
      "Nein, ich meine am Mittwoch im großen Saal.",
      "am Dienstag"
    ),
    (
      "Senden Sie das Dokument bis Freitag an die Buchhaltung.",
      "Entschuldigung, schicken Sie es lieber schon am Donnerstag.",
      "an die Buchhaltung"
    ),
    (
      "Wir planen das Budget für das nächste Quartal am Montag.",
      "Eigentlich sollten wir damit erst am Dienstag starten.",
      "nächste Quartal"
    ),
    (
      "Die Besprechung findet im zweiten Stock bei der Rezeption statt.",
      "Ich meine im dritten Stock neben dem Aufzug.",
      "Rezeption"
    ),
    (
      "Bitte drucken Sie die zwanzig Seiten vor der Pause aus.",
      "Warte, drucken Sie besser nur die ersten zehn Seiten.",
      "Pause"
    ),
    (
      "Der Fahrer wartet unten vor dem Haupteingang auf Sie.",
      "Moment, er steht hinten am Lieferanteneingang.",
      "Haupteingang"
    ),
    // French
    (
      "Nous devons envoyer le dossier complet avant midi à la direction.",
      "Non, envoyez d'abord le résumé au service juridique.",
      "la direction"
    ),
    (
      "Rendez-vous dans la salle de réunion au premier étage demain.",
      "Pardon, la réunion aura lieu au deuxième étage.",
      "premier étage"
    ),
    (
      "Le client souhaite recevoir la facture définitive vendredi matin.",
      "En fait, il préfère la recevoir lundi après-midi.",
      "vendredi matin"
    ),
    (
      "Veuillez préparer trois exemplaires du contrat pour la signature.",
      "Je veux dire cinq exemplaires avec les annexes.",
      "signature"
    ),
    (
      "Nous partirons vers huit heures depuis la gare centrale.",
      "Attends, il vaut mieux partir à sept heures trente.",
      "gare centrale"
    ),
    (
      "Merci de confirmer la réservation pour quatre personnes ce soir.",
      "Attendez, nous serons finalement six personnes à table.",
      "quatre personnes"
    ),
    // Spanish
    (
      "Vamos a revisar el contrato completo mañana por la mañana en la oficina.",
      "Perdón, mejor lo revisamos el jueves por la tarde.",
      "la oficina"
    ),
    (
      "Vamos a revisar el contrato completo mañana por la mañana en la oficina.",
      "Perdon, mejor lo revisamos el jueves por la tarde.",
      "la oficina"
    ),
    (
      "Envía el paquete grande a la sucursal del centro antes del mediodía.",
      "En realidad, mándalo a la oficina principal del norte.",
      "mediodía"
    ),
    (
      "Reserva la sala pequeña para la presentación con el equipo nuevo.",
      "Quiero decir la sala grande del cuarto piso.",
      "equipo nuevo"
    ),
    (
      "Compra los boletos del tren para salir temprano el sábado.",
      "Espera, mejor salimos el domingo por la mañana.",
      "temprano"
    ),
    // Italian
    (
      "Ci vediamo davanti alla stazione centrale alle nove in punto domani.",
      "Scusa, incontriamoci invece davanti al teatro alle dieci.",
      "stazione centrale"
    ),
    (
      "Puoi spedire il pacco azzurro al magazzino di Milano stamattina.",
      "Scusi, lo mandi direttamente alla sede di Torino.",
      "Milano"
    ),
    (
      "Prepariamo la relazione finale per la riunione di venerdì pomeriggio.",
      "Anzi, anticipiamo tutto a giovedì mattina presto.",
      "venerdì pomeriggio"
    ),
    (
      "Prenota un tavolo per due persone nel ristorante vicino al porto.",
      "Voglio dire per quattro persone nella sala interna.",
      "vicino al porto"
    ),
    (
      "Chiama il fornitore prima della pausa pranzo per confermare l'ordine.",
      "Aspetta, sentiamoci prima con il responsabile tecnico.",
      "pausa pranzo"
    ),
    // Portuguese
    (
      "Vamos enviar o relatório financeiro ainda hoje antes das cinco horas.",
      "Não, melhor enviar amanhã logo pela manhã.",
      "cinco horas"
    ),
    (
      "Vamos enviar o relatório financeiro ainda hoje antes das cinco horas.",
      "Nao, melhor enviar amanha logo pela manha.",
      "cinco horas"
    ),
    (
      "Compre as passagens de ônibus para a equipe inteira nesta sexta.",
      "Desculpa, precisamos comprar passagens de avião desta vez.",
      "equipe inteira"
    ),
    (
      "A reunião com os clientes ficou marcada para a sala de vidro.",
      "Na verdade, mudamos para o auditório principal.",
      "sala de vidro"
    ),
    (
      "Guarde todos os arquivos na pasta compartilhada do departamento.",
      "Quer dizer na pasta privada da diretoria.",
      "departamento"
    ),
    // Dutch
    (
      "We sturen de bijgewerkte begroting vandaag naar het hele bestuur toe.",
      "Nee, stuur hem eerst naar de financieel directeur.",
      "hele bestuur"
    ),
    (
      "De presentatie begint om tien uur in de grote vergaderzaal beneden.",
      "Eigenlijk beginnen we om elf uur op de bovenste verdieping.",
      "beneden"
    ),
    (
      "Bestel drie nieuwe schermen voor de werkplekken aan het raam.",
      "Ik bedoel vier grote schermen met een verstelbare voet.",
      "aan het raam"
    ),
    (
      "Bel de leverancier meteen na de lunch over de nieuwe offerte.",
      "Wacht, stuur liever eerst een kort bericht per e-mail.",
      "na de lunch"
    ),
    // Polish
    (
      "Spotkamy się w głównym biurze we wtorek o godzinie dziesiątej rano.",
      "Nie, przełóżmy spotkanie na środę o jedenastej.",
      "dziesiątej rano"
    ),
    (
      "Wyślij wszystkie dokumenty do działu kadr przed końcem tygodnia.",
      "Przepraszam, wyślij je najpierw do naszego kierownika.",
      "końcem tygodnia"
    ),
    (
      "Zamówimy teraz trzy dodatkowe stanowiska pracy do nowego pokoju.",
      "Właściwie potrzebujemy pięciu biurek na przyszły miesiąc.",
      "nowego pokoju"
    ),
    (
      "Zamowimy teraz trzy dodatkowe stanowiska pracy do nowego pokoju.",
      "Wlasciwie potrzebujemy pieciu biurek na przyszly miesiac.",
      "nowego pokoju"
    ),
  ])
  func multilingualCorrectionsStayPairedWithPrecedingSentence(
    targetSentence: String, correctionSentence: String, targetMarker: String
  ) {
    let filler =
      "This is a regular opening sentence that gives enough context before the correction arrives. "
    let prefix = String(repeating: filler, count: 3)
    let suffix = String(
      repeating: "And here is another ordinary follow-up sentence after the correction finishes. ",
      count: 5)
    let full = prefix + targetSentence + " " + correctionSentence + " " + suffix
    let parts = EG1Parts.split(full)

    #expect(parts.count > 1)
    #expect(parts.map { $0.text + $0.separator }.joined() == full)
    #expect(parts.allSatisfy { $0.text.utf16.count <= EG1Parts.most })
    #expect(
      parts.contains {
        $0.text.contains(targetMarker) && $0.text.contains(correctionSentence)
      })
  }

  @Test func hesitationPrefixesWorkAndNonHyphenatedDoesNotMerge() {
    let filler =
      "This is a regular opening sentence that gives enough context before the next part arrives. "
    let prefix = String(repeating: filler, count: 3)
    let target = "Wir treffen uns am Dienstag um zehn Uhr im kleinen Besprechungsraum."
    let correction = "Ähm, nein, ich meine am Mittwoch."
    let suffix = String(repeating: filler, count: 5)
    let textWithHesitation = prefix + target + " " + correction + " " + suffix
    let parts = EG1Parts.split(textWithHesitation)
    #expect(parts.map { $0.text + $0.separator }.joined() == textWithHesitation)
    #expect(parts.contains { $0.text.contains("Besprechungsraum") && $0.text.contains(correction) })

    // "Non-refundable" must not be mistaken for French self-correction "non".
    let longClause =
      "Please review the standard terms carefully before you finalize the hotel reservation today. "
    let nonHyphenText =
      String(repeating: longClause, count: 3)
      + "Non-refundable bookings cannot be changed once the confirmation number is issued. "
      + String(repeating: longClause, count: 4)
    let nonParts = EG1Parts.split(nonHyphenText)
    #expect(nonParts.map { $0.text + $0.separator }.joined() == nonHyphenText)
    #expect(nonParts.allSatisfy { $0.text.utf16.count <= EG1Parts.most })
    let nonPart = nonParts.first { $0.text.contains("Non-refundable") }
    #expect(nonPart != nil)
    #expect(nonPart?.text.utf16.count ?? Int.max <= EG1Parts.target)
  }

  @Test(arguments: [
    // Spanish inverted question mark without trailing ?
    ("es_ES", "¿Puedes enviar el informe hoy", "Claro, te lo envío ahora."),
    ("en_US", "¿Puedes enviar el informe hoy", "Claro, te lo envío ahora."),
    ("es_MX", "Dónde está la sala de reuniones", "Está en el segundo piso."),
    ("es_ES", "Por qué no enviamos el correo hoy", "Porque falta la firma."),
    // French
    ("fr_FR", "Est-ce que tu viens à la réunion demain", "Oui, je viens demain."),
    ("fr_CA", "Pouvez-vous envoyer le rapport ce soir", "Oui, je l'envoie tout de suite."),
    ("fr_FR", "Quel est le prix de cet abonnement", "Il coûte dix euros."),
    // German
    ("de_DE", "Können wir das Treffen auf morgen verschieben", "Ja, wir verschieben es."),
    ("de_AT", "Wie spät ist es jetzt in Berlin", "Es ist zehn Uhr."),
    ("de_DE", "Gibt es noch freie Plätze im Kurs", "Ja, es gibt noch zwei Plätze."),
    // Italian
    ("it_IT", "Qual è l'indirizzo del nuovo ufficio", "È in via Roma 10."),
    ("it_IT", "Puoi dirmi a che ora inizia la riunione", "Inizia alle nove."),
    ("it_CH", "Cos'è successo al server principale", "Si è riavviato."),
    // Portuguese
    ("pt_BR", "Qual é o horário da reunião de hoje", "A reunião começa às dez."),
    ("pt_PT", "Você sabe se a loja já abriu", "Sim, abriu às nove."),
    ("pt_BR", "Será que vai chover mais tarde", "Acho que sim."),
    // Dutch
    ("nl_NL", "Kun je het rapport vandaag nog sturen", "Ja, ik stuur het nu."),
    ("nl_BE", "Is er morgenochtend een vergadering", "Ja, om negen uur."),
    ("nl_NL", "Hoe laat vertrekt de laatste trein", "Om elf uur."),
  ])
  func answeredMultilingualQuestionsAreRefused(
    localeID: String, question: String, reply: String
  ) {
    let locale = Locale(identifier: localeID)
    #expect(EG1Checks.result(reply, of: question, locale: locale) == .failure(.answeredAQuestion))
    #expect(EG1Checks.checked(reply, of: question, locale: locale) == nil)
  }

  @Test(arguments: [
    ("es_ES", "¿Puedes enviar el informe hoy", "¿Puedes enviar el informe hoy?"),
    ("fr_FR", "Pouvez-vous envoyer le rapport ce soir", "Pouvez-vous envoyer le rapport ce soir ?"),
    ("de_DE", "Können wir das Treffen verschieben", "Können wir das Treffen verschieben?"),
    ("it_IT", "Qual è l'indirizzo del nuovo ufficio", "Qual è l'indirizzo del nuovo ufficio?"),
    ("pt_BR", "Qual é o horário da reunião", "Qual é o horário da reunião?"),
    ("nl_NL", "Kun je het rapport vandaag sturen", "Kun je het rapport vandaag sturen?"),
  ])
  func preservedQuestionsAreAccepted(localeID: String, question: String, edited: String) {
    let locale = Locale(identifier: localeID)
    #expect(EG1Checks.checked(edited, of: question, locale: locale) == edited)
  }

  @Test(arguments: [
    (
      "pt_BR",
      "Do ponto de vista técnico tudo está pronto.",
      "Do ponto de vista técnico, tudo está pronto."
    ),
    (
      "es_ES",
      "Como te comenté ayer el proyecto avanza.",
      "Como te comenté ayer, el proyecto avanza."
    ),
    (
      "fr_FR",
      "Quand je rentre je t'appelle tout de suite.",
      "Quand je rentre, je t'appelle tout de suite."
    ),
    (
      "de_DE",
      "Was wir gestern besprochen haben stimmt.",
      "Was wir gestern besprochen haben, stimmt."
    ),
    ("it_IT", "Come abbiamo detto spediamo oggi.", "Come abbiamo detto, spediamo oggi."),
    (
      "nl_NL",
      "Wat we gisteren hebben besproken klopt.",
      "Wat we gisteren hebben besproken, klopt."
    ),
    (
      "en_US",
      "How we handle this depends on the budget.",
      "How we handle this depends on the budget."
    ),
  ])
  func declarativeStatementsAreNotFalselyFlaggedAsQuestions(
    localeID: String, spoken: String, edited: String
  ) {
    let locale = Locale(identifier: localeID)
    #expect(EG1Checks.checked(edited, of: spoken, locale: locale) == edited)
  }

  @Test func unsegmentedScriptsRefuseTruncatedOutputAndAcceptCleanEdits() {
    let japanese = "今日は午後の会議で新しいデザイン案について全員で話し合います"
    #expect(japanese.unicodeScalars.count { !$0.properties.isWhitespace } == 30)
    #expect(
      EG1Checks.result("会議です", of: japanese, locale: Locale(identifier: "ja_JP"))
        == .failure(.tooShort))
    // Also guarded when locale defaults to English if input has zero spaces in CJK script.
    #expect(EG1Checks.result("会議です", of: japanese) == .failure(.tooShort))
    let japaneseClean = "今日は午後の会議で新しいデザイン案について全員で話し合います。"
    #expect(
      EG1Checks.checked(japaneseClean, of: japanese, locale: Locale(identifier: "ja_JP"))
        == japaneseClean)

    let chinese = "我们明天上午九点在三楼大会议室讨论新产品的发布计划"
    #expect(chinese.unicodeScalars.count { !$0.properties.isWhitespace } == 25)
    #expect(
      EG1Checks.result("讨论计划", of: chinese, locale: Locale(identifier: "zh-Hans"))
        == .failure(.tooShort))
    let chineseClean = "我们明天上午九点在三楼大会议室讨论新产品的发布计划。"
    #expect(
      EG1Checks.checked(chineseClean, of: chinese, locale: Locale(identifier: "zh-Hans"))
        == chineseClean)

    let thai = "พรุ่งนี้เช้าเราจะมีประชุมเรื่องแผนงานใหม่ที่ห้องประชุมใหญ่"
    #expect(thai.unicodeScalars.count { !$0.properties.isWhitespace } >= 25)
    #expect(
      EG1Checks.result("ประชุม", of: thai, locale: Locale(identifier: "th_TH"))
        == .failure(.tooShort))

    // Spaced CJK and mixed Latin+CJK cannot bypass the shortening floor even under English locale.
    let spacedChinese = "我们明天上午九点在三楼大会议室讨论， 请带好相关材料"
    #expect(
      EG1Checks.result("讨论材料", of: spacedChinese, locale: Locale(identifier: "en_US"))
        == .failure(.tooShort))
    #expect(
      EG1Checks.result("讨论材料", of: spacedChinese, locale: Locale(identifier: "zh-Hans"))
        == .failure(.tooShort))

    let mixedLatinCJK = "API 文档今天下午五点前在三楼大会议室讨论新产品的发布计划"
    #expect(
      EG1Checks.result("API 文档", of: mixedLatinCJK, locale: Locale(identifier: "en_US"))
        == .failure(.tooShort))
    #expect(
      EG1Checks.checked(
        "API 文档今天下午五点前在三楼大会议室讨论新产品的发布计划。",
        of: mixedLatinCJK,
        locale: Locale(identifier: "en_US"))
        == "API 文档今天下午五点前在三楼大会议室讨论新产品的发布计划。")

    let longMixedEnglishCJK =
      "Please check the new PR for API 文档今天下午五点前在三楼大会议室讨论新产品的发布计划"
    #expect(
      EG1Checks.result("PR 文档", of: longMixedEnglishCJK, locale: Locale(identifier: "en_US"))
        == .failure(.tooShort))

    // Dropping an entire English sentence while keeping a long Japanese clause still trips .tooShort.
    let mixedEnglishAndJapanese =
      "I can set up the room if you bring the slides. 今日は午後の会議で新しいデザイン案について全員で話し合います。"
    let droppedEnglishClause = "今日は午後の会議で新しいデザイン案について全員で話し合います。"
    #expect(
      EG1Checks.result(
        droppedEnglishClause, of: mixedEnglishAndJapanese, locale: Locale(identifier: "en_US"))
        == .failure(.tooShort))
    #expect(
      EG1Checks.result(
        droppedEnglishClause, of: mixedEnglishAndJapanese, locale: Locale(identifier: "ja_JP"))
        == .failure(.tooShort))

    let tibetan = "སང་ཉིན་ཞོགས་པ་ཆུ་ཚོད་དགུ་པར་ཚོགས་ཁང་ནང་དུ་ཚོགས་འདུ་ཚོགས་རྒྱུ་ཡིན།"
    #expect(
      EG1Checks.result("ཚོགས་འདུ།", of: tibetan, locale: Locale(identifier: "en_US"))
        == .failure(.tooShort))

    // Short CJK (< 25 non-whitespace scalars) and non-CJK spaceless token do not trip .tooShort.
    let shortJapanese = "明日の会議は十時です"
    #expect(
      EG1Checks.checked("会議は10時です。", of: shortJapanese, locale: Locale(identifier: "ja_JP"))
        == "会議は10時です。")
    let longToken = "supercalifragilisticexpialidocious"
    #expect(EG1Checks.checked("super", of: longToken) == "super")
    let incidentalCJK = "Send the short draft to 東京"
    #expect(EG1Checks.checked("Send.", of: incidentalCJK) == "Send.")
  }

  @Test func eg1PolishPassesLocaleToChecks() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "eg1-multilingual-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let modelDir = root.appending(path: "model", directoryHint: .isDirectory)
    let cacheDir = root.appending(path: "cache", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
    for name in EG1Folders.modelFiles {
      try Data(name.utf8).write(to: modelDir.appending(path: name))
    }

    let engine = EG1Engine(
      folders: EG1Folders(cacheRoot: cacheDir, key: "stub"),
      loader: { _, prepared in
        FileManager.default.createFile(
          atPath: prepared.appending(path: "weights.static").path, contents: Data("copy".utf8))
        return StubEG1Model { _ in "Oui, nous pouvons nous voir demain matin." }
      })
    engine.use(modelAt: modelDir)
    let prepared = await engine.prepare(modelAt: modelDir)
    #expect(prepared)

    let polish = EG1Polish(engine: engine, budget: .seconds(5))
    let result = await polish.polish(
      "Pouvez-vous envoyer le dossier avant demain", locale: Locale(identifier: "fr_FR"))
    #expect(!result.didPolish)
    #expect(result.fallbackReason == .outputRejected)
    #expect(result.guardTripped == "answeredAQuestion")
    #expect(result.text == "Pouvez-vous envoyer le dossier avant demain")
  }
}
