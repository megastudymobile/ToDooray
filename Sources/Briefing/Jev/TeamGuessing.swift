// Author: JunyoungJung · 2026-12-09
import DooraySync
import Foundation

// 확인 요청의 소속 추정. 전체 브리핑의 AI가 소속을 추정하지 못한 사람을 Jev에 다시 묻는다. Jev는
// 메모리에 이미 있는 팀 가운데 하나를 고르고(Choice), 근거가 정말 그 사람의 팀을 보여 주는지 따로
// 답한다(Noul). 추정으로 쓸지는 `TeamGuessRule`이 정한다. 추정은 확인 요청 칸에 미리 채울 뿐
// 메모리에 기록하지 않는다.

/// 소속을 묻는 근거 하나. 그 사람이 직접 쓴 글만 넣는다.
public struct TeamEvidence: Equatable, Sendable {
    public let source: Source
    /// `예시 팀 방`, `PRJ-12 결제 오류 수정`. 1:1 방처럼 이름이 없으면 비어 있다.
    public let place: String
    public let text: String

    public init(source: Source, place: String, text: String) {
        self.source = source
        self.place = place
        self.text = text
    }
}

/// 사람 한 명의 소속 추정 요청.
public struct TeamGuessRequest: Equatable, Sendable {
    public let person: String
    /// 고를 팀과 메모리에 그 팀으로 적힌 사람. 팀 이름 순서.
    public let teams: [TeamCandidate]
    /// 오래된 순.
    public let evidence: [TeamEvidence]

    public init(person: String, teams: [TeamCandidate], evidence: [TeamEvidence]) {
        self.person = person
        self.teams = teams
        self.evidence = evidence
    }
}

/// 고를 수 있는 팀 하나.
public struct TeamCandidate: Equatable, Sendable {
    public let name: String
    /// 메모리에 이 팀으로 적힌 사람. 이름 순서, 최대 `TeamGuessRule.membersPerTeam`명.
    public let members: [String]
    /// 내 정보의 팀이다.
    public let isMine: Bool

    public init(name: String, members: [String], isMine: Bool) {
        self.name = name
        self.members = members
        self.isMine = isMine
    }
}

/// Jev의 답. 확률은 모두 0...1.
public struct TeamGuessAnswer: Equatable, Sendable {
    /// 팀 이름별 확률. 합은 1이다.
    public let teams: [String: Double]
    /// 근거가 그 사람이 후보 팀 가운데 하나에 속한다는 것을 보여 줄 확률.
    public let evidenceShowsTeam: Double

    public init(teams: [String: Double], evidenceShowsTeam: Double) {
        self.teams = teams
        self.evidenceShowsTeam = evidenceShowsTeam
    }
}

/// 감시기가 소속 추정을 맡기는 길. `JevClient`가 따른다.
public protocol TeamGuessing: Sendable {
    /// 요청마다 결과 하나를 사람 이름으로 돌려준다.
    func guessTeams(_ requests: [TeamGuessRequest]) async -> [String: Result<TeamGuessAnswer, JevFailure>]
}

/// 누구에게 묻고, 답을 추정으로 쓸지 정하는 규칙.
///
/// | 근거가 팀을 보여 줌(Noul) | 가장 높은 팀의 확률 | 결과 |
/// | --- | --- | --- |
/// | 0.7 이상 | 0.7 이상 | 그 팀을 추정으로 채운다 |
/// | 0.7 이상 | 0.7 미만 | 채우지 않는다(팀을 가리지 못함) |
/// | 0.7 미만 | 상관없음 | 채우지 않는다(근거가 부족하거나 목록에 없는 팀) |
public enum TeamGuessRule {
    /// 근거와 팀 확률의 기준. TypeSafe가 권하는 시작값이다.
    public static let threshold = 0.7
    /// 한 번에 묻는 사람 수. 전체 브리핑이 새로 묻는 확인 요청 수와 같다.
    public static let peoplePerRun = MemoryLimit.asksPerLearn
    /// 한 사람에 넣는 근거 수. 최근 것부터.
    public static let evidencePerPerson = 8
    /// 근거 글 하나의 길이.
    public static let evidenceLength = 500
    /// 팀 하나의 설명에 적는 사람 수.
    public static let membersPerTeam = 5
    /// 고를 수 있는 팀 수. Choice는 255개까지 받지만 메모리의 사람 수(100명)를 넘지 않는다.
    public static let maxTeams = 100

    /// 이번 전체 브리핑의 입력으로 물을 사람들. 소속을 묻는 중이고 아직 추정이 없는 사람 가운데, 이번
    /// 입력에 그 사람이 쓴 글이 있는 사람만 확인 요청 순서대로 묻는다. 고를 팀이 둘보다 적으면 묻지 않는다.
    public static func requests(memory: Memory, input: BriefingInput, myName: String?) -> [TeamGuessRequest] {
        let teams = candidates(in: memory)
        guard teams.count >= 2 else { return [] }
        var requests: [TeamGuessRequest] = []
        for ask in memory.asks where ask.kind == .person && ask.missing.contains(.team) && ask.guess[.team] == nil {
            guard ask.name != myName, ask.name != memory.me[.name] else { continue }
            let evidence = evidence(by: ask.name, in: input)
            guard !evidence.isEmpty else { continue }
            requests.append(TeamGuessRequest(person: ask.name, teams: teams, evidence: evidence))
            if requests.count == peoplePerRun { break }
        }
        return requests
    }

    /// 추정으로 쓸 팀. 위 표를 따른다.
    public static func team(from answer: TeamGuessAnswer) -> String? {
        guard answer.evidenceShowsTeam >= threshold,
              let best = answer.teams.max(by: { $0.value < $1.value }),
              best.value >= threshold
        else { return nil }
        return best.key
    }

    /// 추정의 출처. 근거가 가장 많은 곳, 같으면 메신저.
    public static func source(of request: TeamGuessRequest) -> Source {
        let chat = request.evidence.count { $0.source == .chat }
        return chat * 2 >= request.evidence.count ? .chat : .task
    }

    /// 메모리에 적힌 팀(사람의 소속과 내 팀)과 그 팀 사람들.
    static func candidates(in memory: Memory) -> [TeamCandidate] {
        var members: [String: [String]] = [:]
        for (name, entry) in memory.people {
            guard let team = entry[.team] else { continue }
            members[team, default: []].append(name)
        }
        let myTeam = memory.me[.team]
        if let myTeam, members[myTeam] == nil { members[myTeam] = [] }
        return members.keys.sorted().prefix(maxTeams).map { team in
            TeamCandidate(
                name: team,
                members: Array(members[team, default: []].sorted().prefix(membersPerTeam)),
                isMine: team == myTeam
            )
        }
    }

    /// 그 사람이 쓴 메신저 메시지, 업무 댓글, 등록한 업무. 최근 것만 남겨 오래된 순으로 돌려준다.
    static func evidence(by person: String, in input: BriefingInput) -> [TeamEvidence] {
        var found: [(at: Date, evidence: TeamEvidence)] = []
        for message in input.messenger?.messages ?? [] {
            guard case .member(let name, let isMe) = message.sender, !isMe, name == person else { continue }
            found.append((message.sentAt, TeamEvidence(source: .chat, place: message.roomTitle, text: clipped(message.text))))
        }
        for task in input.tasks?.tasks ?? [] {
            let place = "\(task.projectCode)-\(task.number) \(task.subject)"
            if task.authorName == person, task.isNew {
                found.append((task.updatedAt, TeamEvidence(source: .task, place: place, text: clipped(task.body ?? task.subject))))
            }
            for comment in task.comments where comment.authorName == person && !comment.isMine {
                found.append((comment.createdAt, TeamEvidence(source: .task, place: place, text: clipped(comment.text))))
            }
        }
        return found.sorted { $0.at < $1.at }.suffix(evidencePerPerson).map(\.evidence)
    }

    private static func clipped(_ text: String) -> String {
        String(text.prefix(evidenceLength))
    }
}
