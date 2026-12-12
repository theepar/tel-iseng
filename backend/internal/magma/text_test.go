package magma

import "testing"

func TestPlainTextCleansWordMarkup(t *testing.T) {
	cases := map[string]string{
		"<p class=\"MsoNormal\" style=\"text-align: justify;\"><span style=\"color: black;\">1. Tetap tenang.</span></p>\r\n<p class=\"MsoNormal\"><span>2. Jauhi\r\ntebing&nbsp;curam.</span></p>": "1. Tetap tenang.\n2. Jauhi tebing curam.",
		"<ul><li>Satu</li><li>Dua &amp; tiga</li></ul>":     "- Satu\n- Dua & tiga",
		"<!--[if gte mso 9]>x<![endif]-->Aman<br/>Waspada": "Aman\nWaspada",
		"Baris satu\nJarak < 5 km & > 1 km":                "Baris satu\nJarak < 5 km & > 1 km",
		"  teks biasa  ":                                   "teks biasa",
	}
	for in, want := range cases {
		if got := plainText(in); got != want {
			t.Errorf("plainText(%q) = %q, want %q", in, got, want)
		}
	}
}
