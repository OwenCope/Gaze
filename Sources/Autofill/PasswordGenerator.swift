import Foundation

/// Strong passwords in the shape Apple suggests: three groups of six, joined by dashes,
/// with one capital and one digit (`kQwpnz-3vfazu-bemxoh`). Easy to read aloud and type
/// on a phone, and about 71 bits from the system's secure random source.
enum PasswordGenerator {
	private static let consonants = Array("bcdfghjkmnpqrstvwxz")
	private static let vowels = Array("aeiouy")

	static func make() -> String {
		var random = SystemRandomNumberGenerator()
		return make(using: &random)
	}

	static func make<R: RandomNumberGenerator>(using random: inout R) -> String {
		var characters: [Character] = []
		for group in 0..<3 {
			if group > 0 { characters.append("-") }
			for position in 0..<6 {
				// Consonant, vowel, consonant: syllables read more easily than noise.
				let pool = position % 3 == 1 ? vowels : consonants
				characters.append(pool[Int.random(in: 0..<pool.count, using: &random)])
			}
		}
		let letters = characters.indices.filter { characters[$0] != "-" }
		let digitAt = letters[Int.random(in: 0..<letters.count, using: &random)]
		characters[digitAt] = Character(String(Int.random(in: 0...9, using: &random)))
		let capitals = letters.filter { $0 != digitAt }
		let capitalAt = capitals[Int.random(in: 0..<capitals.count, using: &random)]
		characters[capitalAt] = Character(characters[capitalAt].uppercased())
		return String(characters)
	}

	/// A rough strength for the editor's hint: weak, fair or strong.
	enum Strength: Int, Comparable {
		case weak, fair, strong
		static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
	}

	static func strength(of password: String) -> Strength {
		guard password.count >= 8 else { return .weak }
		var kinds = 0
		if password.contains(where: \.isLowercase) { kinds += 1 }
		if password.contains(where: \.isUppercase) { kinds += 1 }
		if password.contains(where: \.isNumber) { kinds += 1 }
		if password.contains(where: { !$0.isLetter && !$0.isNumber }) { kinds += 1 }
		if password.count >= 16 && kinds >= 2 { return .strong }
		if password.count >= 12 && kinds >= 3 { return .strong }
		return kinds >= 2 ? .fair : .weak
	}
}
