import Foundation
import Testing

@testable import EnviousWisprCore

struct EmailEnvelopeTests {
  private typealias Language = EmailEnvelope.Language

  private func normalizedWords(_ text: String) -> [String] {
    text.lowercased().split(whereSeparator: \.isWhitespace)
      .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.;?")) }
      .filter { !$0.isEmpty }
  }

  @Test func resolvesRegionalAndBareLanguageCodes() {
    #expect(Language(code: "en") == .english)
    #expect(Language(code: "en-GB") == .english)
    #expect(Language(code: "de_DE") == .german)
    #expect(Language(code: "fr-CA") == .french)
    #expect(Language(code: "es-MX") == .spanish)
    #expect(Language(code: "it") == .italian)
    #expect(Language(code: "it-IT") == .italian)
    #expect(Language(code: "it_IT") == .italian)
    #expect(Language(code: "pt") == .portuguese)
    #expect(Language(code: "pt-BR") == .portuguese)
    #expect(Language(code: "pt-PT") == .portuguese)
    #expect(Language(code: "pt_BR") == .portuguese)
    #expect(Language(code: "ja") == nil)
    #expect(Language(code: nil) == nil)
  }

  @Test(
    "Lays out Italian and Portuguese emails cleanly",
    arguments: [
      (
        "it-IT",
        "Ciao Marco, ti mando il file oggi. Cordiali saluti, Luca.",
        "Ciao Marco,\n\nTi mando il file oggi.\n\nCordiali saluti,\nLuca"
      ),
      (
        "it",
        "Gentile Sig.ra Rossi, allego il contratto. Cordiali saluti, Luca.",
        "Gentile Sig.ra Rossi,\n\nAllego il contratto.\n\nCordiali saluti,\nLuca"
      ),
      (
        "it",
        "Buongiorno Sig.ra Rossi, allego il contratto. Distinti saluti, Dott.ssa Bianchi.",
        "Buongiorno Sig.ra Rossi,\n\nAllego il contratto.\n\nDistinti saluti,\nDott.ssa Bianchi"
      ),
      (
        "it",
        "Gentile team, la riunione è spostata. A presto, Luca.",
        "Gentile team,\n\nLa riunione è spostata.\n\nA presto,\nLuca"
      ),
      (
        "it",
        "Gentile responsabile, invio il preventivo. A domani, Luca.",
        "Gentile responsabile,\n\nInvio il preventivo.\n\nA domani,\nLuca"
      ),
      (
        "it",
        "Caro Marco, ci sentiamo domani. Un caro saluto, Giulia.",
        "Caro Marco,\n\nCi sentiamo domani.\n\nUn caro saluto,\nGiulia"
      ),
      (
        "it",
        "Ciao a tutti, il documento è pronto. Un saluto, Luca.",
        "Ciao a tutti,\n\nIl documento è pronto.\n\nUn saluto,\nLuca"
      ),
      (
        "it",
        "Buonasera Marco puoi mandare il file? Grazie mille, Luca.",
        "Buonasera Marco,\n\nPuoi mandare il file?\n\nGrazie mille,\nLuca"
      ),
      (
        "it",
        "Gentile Sig.ra Rossi, allego il file. Cordiali saluti, Sig.ra Bianchi.",
        "Gentile Sig.ra Rossi,\n\nAllego il file.\n\nCordiali saluti,\nSig.ra Bianchi"
      ),
      (
        "it",
        "Gentile Dott.ssa Bianchi, allego il file. Cordiali saluti, Prof.ssa Verdi.",
        "Gentile Dott.ssa Bianchi,\n\nAllego il file.\n\nCordiali saluti,\nProf.ssa Verdi"
      ),
      (
        "it",
        "Caro Prof. Rossi, la riunione è spostata. Cordiali saluti, Prof. Conti.",
        "Caro Prof. Rossi,\n\nLa riunione è spostata.\n\nCordiali saluti,\nProf. Conti"
      ),
      (
        "it",
        "Egregio Avv. Conti, allego la bozza. Distinti saluti, Avv. Rossi.",
        "Egregio Avv. Conti,\n\nAllego la bozza.\n\nDistinti saluti,\nAvv. Rossi"
      ),
      (
        "it",
        "Ciao Marco, ho sentito il Dott. Conti questa mattina presto, grazie Dott. Luca.",
        "Ciao Marco,\n\nHo sentito il Dott. Conti questa mattina presto.\n\nGrazie,\nDott. Luca"
      ),
      (
        "it",
        "Ciao Marco, ti mando il file. A domani!",
        "Ciao Marco,\n\nTi mando il file.\n\nA domani!"
      ),
      (
        "pt-BR",
        "Olá Ana, envio o relatório hoje. Atenciosamente, João.",
        "Olá Ana,\n\nEnvio o relatório hoje.\n\nAtenciosamente,\nJoão"
      ),
      (
        "pt-PT",
        "Prezado cliente, o pedido está pronto. Até breve, Ana.",
        "Prezado cliente,\n\nO pedido está pronto.\n\nAté breve,\nAna"
      ),
      (
        "pt",
        "Prezada Sra. Silva, envio o contrato. Com os melhores cumprimentos, Dra. Costa.",
        "Prezada Sra. Silva,\n\nEnvio o contrato.\n\nCom os melhores cumprimentos,\nDra. Costa"
      ),
      (
        "pt",
        "Prezada Sr.ª Silva, envio o contrato hoje. Atenciosamente, Dr.ª Costa.",
        "Prezada Sr.ª Silva,\n\nEnvio o contrato hoje.\n\nAtenciosamente,\nDr.ª Costa"
      ),
      (
        "pt",
        "Prezada Prof.a Silva, envio o resumo. Atenciosamente, Eng.º Costa.",
        "Prezada Prof.a Silva,\n\nEnvio o resumo.\n\nAtenciosamente,\nEng.º Costa"
      ),
      (
        "pt",
        "Prezada Eng.ª, envio o contrato hoje. Atenciosamente, João.",
        "Prezada Eng.ª,\n\nEnvio o contrato hoje.\n\nAtenciosamente,\nJoão"
      ),
      (
        "pt",
        "Prezado Eng.o Mendes, segue o ficheiro. Com os melhores cumprimentos, Eng.a Alves.",
        "Prezado Eng.o Mendes,\n\nSegue o ficheiro.\n\nCom os melhores cumprimentos,\nEng.a Alves"
      ),
      (
        "pt",
        "Ola Ana, envio o relatorio hoje. Ate breve, Joao.",
        "Ola Ana,\n\nEnvio o relatorio hoje.\n\nAte breve,\nJoao"
      ),
      (
        "pt",
        "Oi pessoal, tudo bem? Um abraco, Pedro.",
        "Oi pessoal,\n\nTudo bem?\n\nUm abraco,\nPedro"
      ),
      (
        "pt",
        "Bom dia Marcos, envio o documento. Muito obrigado desde ja, Lucas.",
        "Bom dia Marcos,\n\nEnvio o documento.\n\nMuito obrigado desde ja,\nLucas"
      ),
      (
        "pt",
        "Olá Ana, envio os dados. Até amanhã!",
        "Olá Ana,\n\nEnvio os dados.\n\nAté amanhã!"
      ),
      (
        "pt",
        "Caro João, seguem os dados. Um abraço, Pedro.",
        "Caro João,\n\nSeguem os dados.\n\nUm abraço,\nPedro"
      ),
      (
        "pt",
        "Bom dia a todos, a reunião começa às dez. Muito obrigado, Maria.",
        "Bom dia a todos,\n\nA reunião começa às dez.\n\nMuito obrigado,\nMaria"
      ),
      (
        "pt",
        "Olá Ana podes enviar o ficheiro hoje, obrigada?",
        "Olá Ana,\n\nPodes enviar o ficheiro hoje?\n\nObrigada"
      ),
    ])
  func laysOutItalianAndPortugueseEmails(code: String, text: String, expected: String) throws {
    let language = try #require(Language(code: code))
    let layout = try #require(EmailEnvelope.layout(text, language: language))
    #expect(layout.text == expected)
    #expect(layout.hasSignOff)
    #expect(normalizedWords(text) == normalizedWords(layout.text))
  }

  @Test(
    "Leaves refusals, deadlines, and non-email sentences untouched",
    arguments: [
      ("it", "No, grazie."),
      ("it", "Sì, grazie."),
      ("it", "Va bene, vengo anch'io domani mattina. Sì, grazie."),
      ("it", "Ho già deciso che rispondo di sì, grazie."),
      ("it", "Quando me l'hanno offerto ho detto no, grazie."),
      ("it", "Potete mandare i documenti, a presto."),
      ("it", "Inoltra il file alla Sig.ra. Grazie, Luca."),
      ("it", "Inoltra il file all’Ing. Grazie, Luca."),
      ("it", "Inoltra il file all’Sig.ra. Grazie, Luca."),
      ("it", "Caro prezzo, è troppo alto."),
      ("it", "Ciao Marco,\n\nCome stai?\n\nCordiali saluti,\nLuca"),
      ("it", "Gentile Sig.ra Rossi,\n\nAllego il file. Cordiali saluti, Sig.ra Rossi."),
      ("pt", "Não, obrigado."),
      ("pt", "Não, obrigada."),
      ("pt", "Sim, obrigada."),
      ("pt", "Tudo certo, pode deixar assim mesmo. Sim, obrigada."),
      ("pt", "Tudo certo, pode confirmar que sim, obrigada."),
      ("pt", "Quando ofereceram eu disse não, obrigado."),
      ("pt", "Podem enviar os documentos, até amanhã."),
      ("pt", "Podem enviar os documentos, ate amanha."),
      ("pt", "Caro amigo, isso custa muito."),
    ])
  func leavesNonEmailsAlone(code: String, text: String) throws {
    let language = try #require(Language(code: code))
    #expect(EmailEnvelope.layout(text, language: language) == nil)
  }

  @Test func honorsAnyAddresseeDistinctionsAndSendsProtection() {
    // "caro" / "cara" require a named person, not a generic lowercase noun.
    #expect(
      EmailEnvelope.layout(
        "Caro amico, ti mando il file. Cordiali saluti, Luca.", language: .italian)?.text
        == "Caro amico, ti mando il file.\n\nCordiali saluti,\nLuca")
    #expect(
      EmailEnvelope.layout(
        "Caro amigo, envio o ficheiro. Atenciosamente, Ana.", language: .portuguese)?.text
        == "Caro amigo, envio o ficheiro.\n\nAtenciosamente,\nAna")

    // Sending regards in a sentence is not treated as a sign-off.
    #expect(
      EmailEnvelope.layout(
        "Ciao Marco, ti mando i miei cordiali saluti", language: .italian)?.text
        == "Ciao Marco,\n\nTi mando i miei cordiali saluti")
    #expect(
      EmailEnvelope.layout(
        "Olá Ana, envie os meus cumprimentos, Pedro.", language: .portuguese)?.text
        == "Olá Ana,\n\nEnvie os meus cumprimentos, Pedro.")

    // Signing with the addressee's own name (even with a title) is not treated as a sign-off.
    #expect(
      EmailEnvelope.layout(
        "Gentile Sig.ra Rossi, allego il file. Cordiali saluti, Sig.ra Rossi.", language: .italian)
        == EmailEnvelope.Layout(
          text: "Gentile Sig.ra Rossi,\n\nAllego il file. Cordiali saluti, Sig.ra Rossi.",
          hasSignOff: false))

    // Body-sentence addressees with period-in-title are recognized whole and not split as senders.
    #expect(
      EmailEnvelope.layout(
        "Ciao Marco, ho allegato il file. Sig.ra Rossi, può confermare la ricezione? Grazie, Sig.ra Rossi.",
        language: .italian)
        == EmailEnvelope.Layout(
          text:
            "Ciao Marco,\n\nHo allegato il file. Sig.ra Rossi, può confermare la ricezione? Grazie, Sig.ra Rossi.",
          hasSignOff: false))
    #expect(
      EmailEnvelope.layout(
        "Ciao Marco, ho allegato il file. Dott.ssa Verdi, può confermare? Grazie, Dott.ssa Verdi.",
        language: .italian)
        == EmailEnvelope.Layout(
          text:
            "Ciao Marco,\n\nHo allegato il file. Dott.ssa Verdi, può confermare? Grazie, Dott.ssa Verdi.",
          hasSignOff: false))
    #expect(
      EmailEnvelope.layout(
        "Olá Ana, anexei o arquivo. Sr.ª Costa, pode confirmar? Obrigada, Sr.ª Costa.",
        language: .portuguese)
        == EmailEnvelope.Layout(
          text: "Olá Ana,\n\nAnexei o arquivo. Sr.ª Costa, pode confirmar? Obrigada, Sr.ª Costa.",
          hasSignOff: false))

    // Newline sentence breaks keep body addressees intact and elided titles guard trailing stops.
    #expect(
      EmailEnvelope.layout(
        "Hi Maya, I sent the file\nTom, can you check it? Thanks, Tom.",
        language: .english)
        == EmailEnvelope.Layout(
          text: "Hi Maya,\n\nI sent the file\nTom, can you check it? Thanks, Tom.",
          hasSignOff: false))
    #expect(
      EmailEnvelope.layout(
        "Ciao Marco, inoltra il file all’Ing. Grazie, Luca.",
        language: .italian)
        == EmailEnvelope.Layout(
          text: "Ciao Marco,\n\nInoltra il file all’Ing. Grazie, Luca.",
          hasSignOff: false))
  }

  @Test func nearbyWritingRequiresGreetingAndSignOffForItalianAndPortuguese() {
    let box = NearbyWriting.Surroundings(before: "", takesLetters: true)
    let itEmail = "Ciao Marco, ti mando il file oggi. Cordiali saluti, Luca."
    let itChat = "Ciao Marco, come stai?"
    #expect(
      NearbyWriting.text(itEmail, in: box, locale: Locale(identifier: "it_IT"))
        == "Ciao Marco,\n\nTi mando il file oggi.\n\nCordiali saluti,\nLuca")
    #expect(NearbyWriting.text(itChat, in: box, locale: Locale(identifier: "it_IT")) == itChat)

    let ptEmail = "Olá Ana, envio o relatório hoje. Atenciosamente, João."
    let ptChat = "Olá Ana, tudo bem?"
    #expect(
      NearbyWriting.text(ptEmail, in: box, locale: Locale(identifier: "pt_BR"))
        == "Olá Ana,\n\nEnvio o relatório hoje.\n\nAtenciosamente,\nJoão")
    #expect(
      NearbyWriting.text(ptEmail, in: box, locale: Locale(identifier: "pt_PT"))
        == "Olá Ana,\n\nEnvio o relatório hoje.\n\nAtenciosamente,\nJoão")
    #expect(NearbyWriting.text(ptChat, in: box, locale: Locale(identifier: "pt_BR")) == ptChat)
  }

  @Test func preservesAllWordsAcrossAllSixLanguages() throws {
    let samples: [(Language, String)] = [
      (.english, "Hi Maria, can we move the review to Tuesday? Thanks, Elena."),
      (.german, "Hallo Maria, können wir das verschieben? Viele Grüße Elena."),
      (.french, "Bonjour Marie, peut-on déplacer la réunion ? Merci, Élena."),
      (.spanish, "¡Hola María! ¿Podemos moverla? Saludos, Elena."),
      (.italian, "Gentile Sig.ra Rossi, allego il contratto. Cordiali saluti, Luca."),
      (.portuguese, "Prezado cliente, o pedido está pronto. Até breve, Ana."),
    ]
    #expect(Set(samples.map(\.0)) == Set(Language.allCases))
    for (language, sample) in samples {
      let layout = try #require(EmailEnvelope.layout(sample, language: language))
      #expect(normalizedWords(sample) == normalizedWords(layout.text))
      #expect(layout.hasSignOff)
    }
  }
}
