// Ported from: tools/inflector/singularize_test.go
import 'package:pocketdox/src/tools/inflector/singularize.dart';
import 'package:test/test.dart';

void main() {
  group('Singularize', () {
    final List<(String, String)> scenarios = <(String, String)>[
    ('abcnese', 'abcnese'),
    ('deer', 'deer'),
    ('sheep', 'sheep'),
    ('measles', 'measles'),
    ('pox', 'pox'),
    ('media', 'media'),
    ('bliss', 'bliss'),
    ('sea-bass', 'sea-bass'),
    ('Statuses', 'Status'),
    ('Feet', 'Foot'),
    ('Teeth', 'Tooth'),
    ('abcmenus', 'abcmenu'),
    ('Quizzes', 'Quiz'),
    ('Matrices', 'Matrix'),
    ('Vertices', 'Vertex'),
    ('Indices', 'Index'),
    ('Aliases', 'Alias'),
    ('Alumni', 'Alumnus'),
    ('Bacilli', 'Bacillus'),
    ('Cacti', 'Cactus'),
    ('Fungi', 'Fungus'),
    ('Nuclei', 'Nucleus'),
    ('Radii', 'Radius'),
    ('Stimuli', 'Stimulus'),
    ('Syllabi', 'Syllabus'),
    ('Termini', 'Terminus'),
    ('Viri', 'Virus'),
    ('Faxes', 'Fax'),
    ('Crises', 'Crisis'),
    ('Axes', 'Axis'),
    ('Shoes', 'Shoe'),
    ('abcoes', 'abco'),
    ('Houses', 'House'),
    ('Mice', 'Mouse'),
    ('abcxes', 'abcx'),
    ('Movies', 'Movie'),
    ('Series', 'Series'),
    ('abcquies', 'abcquy'),
    ('Relatives', 'Relative'),
    ('Drives', 'Drive'),
    ('aardwolves', 'aardwolf'),
    ('Analyses', 'Analysis'),
    ('Diagnoses', 'Diagnosis'),
    ('People', 'Person'),
    ('Men', 'Man'),
    ('Children', 'Child'),
    ('News', 'News'),
    ('Netherlands', 'Netherlands'),
    ('Tableaus', 'Tableau'),
    ('Currencies', 'Currency'),
    ('abcs', 'abc'),
    ('abc', 'abc'),
    ];

    for (final (String word, String expected) in scenarios) {
      test(word, () {
        final String result = singularize(word);
        expect(result, expected);
      });
    }
  });
}
