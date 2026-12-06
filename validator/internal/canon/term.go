package canon

type Term struct {
	Canonical string
	Variants  []string
	Source    string
	Line      int
}

type Discrepancy struct {
	Canonical string
	Observed  string
	Source    string
	Line      int
	Column    int
	Context   string
	Message   string
}
