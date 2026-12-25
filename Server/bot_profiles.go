package main

import (
	"math"
	"strings"
)

// Pair given and family names within each pool. Draw without replacement
// per course, independently of any real rider accounts or activity.
var botNames = func() []string {
	var names []string
	for _, group := range [][2]string{
		{"Mia Theo Alex Sam Erin Ruby Liam Chris", "Hayes Palmer Reid Quinn Clarke Walsh Davis Elliott"},
		{"Ana Diego Inés Luis Mar Sol Leo Javier", "Ortiz Ramos Cruz Vega Ruiz Reyes León Díaz"},
		{"Emi Sora Yui Haru Yuki Ren Riku Aoi", "Sato Mori Kato Arai Ito Hara Kubo Endo"},
		{"Felix Greta Mia Lukas Paul Lara Jan Ida", "Koch Wolf Hahn Klein Braun Weber Lange Graf"},
		{"Noor Daan Lars Bram Maud Lieke Tess Luuk", "Jansen Vos Smit Bakker Bos Visser Dekker Meijer"},
		{"Ada Chidi Kemi Tobi Amaka Femi Sade Emeka", "Okoro Obi Eze Bello Adeyemi Okeke Balogun Ojo"},
		{"Arun Neha Maya Rohan Isha Dev Asha Ravi", "Shah Rao Kapoor Singh Bose Mehta Patel Gupta"},
		{"Ivo Sofia João Caio Luísa Rui Bia André", "Lima Melo Alves Rocha Santos Silva Dias Costa"},
		{"Ève Hugo Alice Léa Jules Zoé Luc Marc", "Morel Petit Roy Fabre Martin Blanc Caron Colin"},
		{"Minji Jisu Hyun Jae Yuna Jiho Sora Jun", "Kim Park Lee Choi Kang Han Shin Lim"},
		{"Nora Omar Lina Amir Sara Ziad Leila Rami", "Haddad Nasser Khalil Saleh Mansour Amin Saad Ali"},
		{"Luca Giulia Enzo Anna Marco Viola Paolo Eva", "Rossi Villa Riva Conti Costa Gallo Rizzo Ricci"},
		{"Ewa Kuba Jan Zofia Igor Maja Olek Iga", "Nowak Mazur Woźniak Wójcik Kaczmarek Król Zając Dudek"},
		{"Wei Lin Mei Jie Lei Yan Kai Ning", "Wang Chen Liu Wu Zhang Yang Xu Zhou"},
		{"Liv Erik Astrid Axel Ebba Oskar Freja Nils", "Lind Holm Lund Berg Dahl Ek Nyberg Sand"},
		{"Elif Ali Ece Cem Aylin Deniz Eren Can", "Kaya Çelik Yıldız Aydın Arslan Aslan Demir Yılmaz"},
	} {
		for _, first := range strings.Fields(group[0]) {
			for _, last := range strings.Fields(group[1]) {
				names = append(names, first+" "+last)
			}
		}
	}
	return names
}()

var botBikes = []string{"terraRace", "brff", "backroadAL", "retro", "wechsel", "lavender", "vanyon", "huso", "intec"}
var botJerseys = []int{0x1666ca, 0xee534b, 0xf0b62c, 0xf6f1e4, 0x9859d5, 0x3ec7cc, 0x243957, 0xea769f, 0xda5518, 0x358780}

// Elevation waves from RideRoute.swift, in metres, cycles per lap and radians.
// A course with no waves is level. Differentiate with respect to road distance
// to get the vertical component of the unit tangent used by the bike model.
type hillWave struct{ height, cycles, offset float64 }

var botHills = map[string][]hillWave{
	"azure":        {{24, 2, -0.30}, {-7, 4, 0.6 + math.Pi/2}, {-3.5, 7, 0.2}, {1.15, 14, 2.45}},
	"dunes":        {{4, 2, -1.7}, {1.7, 4, 1.4}, {0.65, 7, 1.47}},
	"fjord":        {{21, 3, 1.9}, {10.5, 6, -1.3}, {3.8, 11, 0.2}, {1.75, 17, 2.1}},
	"alpine":       {{142, 1, -1.25}, {54, 2, 1.74}, {21, 5, 2.26}, {6.5, 13, -1.15}, {2.3, 25, 0.23}},
	"blossom":      {{9.8, 2, 1.2}, {4.5, 4, -1.7}, {1.1, 9, 1.1}},
	"canyon":       {{53, 2, -0.65}, {21, 4, 2.58}, {8.3, 9, -1.65}, {3.2, 19, 1.8}},
	"ember":        {{82, 2, -1.8}, {43, 3, 0.07}, {10.4, 8, 2.5}, {3.8, 17, 1.1}},
	"midnight":     {{4.5, 3, -0.6}, {2.1, 6, 2.64}, {1.2, 12, -2.16}},
	"neonsprint":   {{2.4, 1, -1.7}, {0.8, 3, 0.8}},
	"cinderkick":   {{18, 2, -1.25}, {6, 4, 0.65}, {1.8, 8, 1.55}},
	"oasisrollers": {{4.8, 4, -0.92}, {1.6, 7, 1.45}, {0.8, 13, -1.7}},
	"orchardhills": {{14, 3, -0.48}, {6, 5, -1.72}, {2, 11, 0.83}},
	"mesasteps":    {{43, 2, -1.56}, {12, 6, 1.45}, {4, 10, -1.32}},
	"glacierrise":  {{42, 1, -1.48}, {8, 3, 0.97}, {2, 7, -0.4}},
	"beaconroad":   {{17, 2, 1.12}, {4.5, 5, -1.25}, {2, 8, 0.35}},
	"summitpass":   {{244, 1, -1.52}, {23, 2, 1.21}, {6, 7, -0.8}},
}

func (p *botPack) rise(position float64) float64 {
	omega := 2 * math.Pi / p.lap
	sum := 0.0
	for _, w := range p.hills {
		sum += w.height * w.cycles * math.Cos(w.cycles*omega*position+w.offset)
	}
	return sum * omega
}
