package manuscript

type Problem struct {
	Rule    string
	Line    int
	Column  int
	Matched string
	Message string
}

type Chapter struct {
	Path              string
	Title             string
	Number            int
	Story             string
	Series            string
	Part              string
	POV               string
	Status            string
	DeclaredWordCount int
	HasWordCount      bool
	Body              string
	BodyLine          int
}
