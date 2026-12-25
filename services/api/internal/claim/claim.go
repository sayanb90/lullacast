// Package claim holds the two proofs a phone gives the server. README.md
// explains why they are built this way.
//
// The server uses only the Verify functions and StationID. The rest is what a
// phone does, kept here so that the tests and the load test exercise the same
// rules the app has to follow.
package claim

import (
	"crypto/ed25519"
	"crypto/hkdf"
	"crypto/sha256"
	"encoding/base64"
)

const (
	stationContext   = "lullacast/station/v1"
	caregiverContext = "lullacast/caregiver/v1"
	joinContext      = "lullacast/join/v1"
)

// Encoding is how keys, nonces, ids and signatures are written.
var Encoding = base64.RawURLEncoding

// StationID is the id that belongs to a Station's public key, and to no other.
func StationID(station ed25519.PublicKey) string {
	sum := sha256.Sum256(station)
	return Encoding.EncodeToString(sum[:16])
}

// JoinKey derives a Caregiver's signing key from the pairing secret. Both
// phones can compute it; the server only ever sees its public half.
func JoinKey(pairingSecret []byte) (ed25519.PrivateKey, error) {
	seed, err := hkdf.Key(sha256.New, pairingSecret, nil, joinContext, ed25519.SeedSize)
	if err != nil {
		return nil, err
	}
	return ed25519.NewKeyFromSeed(seed), nil
}

func SignStation(station ed25519.PrivateKey, nonce string, join ed25519.PublicKey) []byte {
	return ed25519.Sign(station, stationMessage(nonce, join))
}

func VerifyStation(station ed25519.PublicKey, nonce string, join ed25519.PublicKey, sig []byte) bool {
	return len(station) == ed25519.PublicKeySize && len(join) == ed25519.PublicKeySize &&
		ed25519.Verify(station, stationMessage(nonce, join), sig)
}

func SignCaregiver(join ed25519.PrivateKey, nonce, stationID string) []byte {
	return ed25519.Sign(join, caregiverMessage(nonce, stationID))
}

func VerifyCaregiver(join ed25519.PublicKey, nonce, stationID string, sig []byte) bool {
	return len(join) == ed25519.PublicKeySize &&
		ed25519.Verify(join, caregiverMessage(nonce, stationID), sig)
}

// The join key is inside the Station's signature, so nobody can swap in their own.
func stationMessage(nonce string, join ed25519.PublicKey) []byte {
	return []byte(stationContext + "\n" + nonce + "\n" + Encoding.EncodeToString(join))
}

func caregiverMessage(nonce, stationID string) []byte {
	return []byte(caregiverContext + "\n" + nonce + "\n" + stationID)
}
