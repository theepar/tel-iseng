package groups

import "time"

type Member struct {
	DeviceID    string `json:"device_id"`
	DisplayName string `json:"display_name"`
	JoinedAt    int64  `json:"joined_at"`
	PubKey      string `json:"pubkey"`
	EncPub      string `json:"enc_pub,omitempty"`
	EncSig      string `json:"enc_sig,omitempty"`
}

type Group struct {
	ID             string   `json:"id"`
	Name           string   `json:"name"`
	Secret         string   `json:"secret"`
	SecretVersion  int      `json:"secret_version"`
	InvitesEnabled bool     `json:"invites_enabled"`
	CodeMode       string   `json:"code_mode"`
	CreatedAt      int64    `json:"created_at"`
	Members        []Member `json:"members"`
}

type Summary struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	MemberCount int    `json:"member_count"`
}

type Event struct {
	ID         int64  `json:"id"`
	Type       string `json:"type"`
	Actor      string `json:"actor"`
	ActorName  string `json:"actor_name"`
	Target     string `json:"target,omitempty"`
	TargetName string `json:"target_name,omitempty"`
	At         int64  `json:"at"`
}

type Invite struct {
	Mode       string
	Code       string
	ValidUntil time.Time
}

type KickResult struct {
	Kicked bool `json:"kicked"`
	Votes  int  `json:"votes"`
	Needed int  `json:"needed"`
}

type Voucher struct {
	By  string `json:"by"`
	TS  int64  `json:"ts"`
	Sig string `json:"sig"`
}

type JoinRequest struct {
	GroupID     string   `json:"group_id"`
	DisplayName string   `json:"display_name"`
	Code        string   `json:"code,omitempty"`
	Voucher     *Voucher `json:"voucher,omitempty"`
}
