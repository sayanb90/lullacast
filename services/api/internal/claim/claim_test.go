package claim

import (
	"bytes"
	"crypto/ed25519"
	"testing"
)

// The app must produce exactly these. They are also in README.md.
func TestVectors(t *testing.T) {
	station := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{1}, 32))
	public := station.Public().(ed25519.PublicKey)
	join, err := JoinKey(bytes.Repeat([]byte{2}, 32))
	if err != nil {
		t.Fatal(err)
	}
	joinPublic := join.Public().(ed25519.PublicKey)
	const nonce = "nonce"
	id := StationID(public)
	bySelf, byCaregiver := SignStation(station, nonce, joinPublic), SignCaregiver(join, nonce, id)
	for name, v := range map[string][2]string{
		"station public key":  {Encoding.EncodeToString(public), "iojj3XQJ8ZX9UtstPLpdcspnCb8dlBIb83SIAbQPb1w"},
		"station id":          {id, "NHUPmL1Z_PyUbaRaqr6TOw"},
		"join public key":     {Encoding.EncodeToString(joinPublic), "F7Kesec_rI5Cp4BZjhek5d_-6B9DFfHZhUSVwqoAuOI"},
		"station signature":   {Encoding.EncodeToString(bySelf), "CZgYyRYbuv37wf1kLqGv7ntuve1XWDEdfxoD_H62ScK1fADJwbiIE4r_fiJ_zeKA0XB65skbnTJdxKtMyrAWDA"},
		"caregiver signature": {Encoding.EncodeToString(byCaregiver), "dFYWHlBkZVH08sWMJS24WSUn4DtkGVuG40XWWnFV9WuEhIfkk5g8NkPabohvWc_r7yrsx1Fu-1-J9H3aAgmADg"},
	} {
		if v[0] != v[1] {
			t.Errorf("%s: got %s, want %s", name, v[0], v[1])
		}
	}
	if !VerifyStation(public, nonce, joinPublic, bySelf) || !VerifyCaregiver(joinPublic, nonce, id, byCaregiver) {
		t.Error("a genuine proof was refused")
	}
	if VerifyStation(public, nonce, public, bySelf) {
		t.Error("the join key could be swapped")
	}
	if VerifyStation(nil, nonce, joinPublic, bySelf) || VerifyCaregiver(nil, nonce, id, byCaregiver) {
		t.Error("a missing key was accepted")
	}
}
