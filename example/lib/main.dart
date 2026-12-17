import 'package:flutter/material.dart';
import 'package:fog_edge_blur/fog_edge_blur.dart';

void main() => runApp(const MyApp());

class MyApp extends StatefulWidget {
  const MyApp({super.key});
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  EdgeAlign _edge = EdgeAlign.top;
  double _sigma = 6;
  double _transition = .6;
  bool _tilted = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'FogEdgeBlur',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
    home: Scaffold(
      appBar: AppBar(title: const Text('FogEdgeBlur')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                DropdownButton<EdgeAlign>(
                  value: _edge,
                  items: [
                    for (final edge in EdgeAlign.values)
                      DropdownMenuItem(value: edge, child: Text(edge.name)),
                  ],
                  onChanged: (edge) => setState(() => _edge = edge!),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => setState(() => _tilted = !_tilted),
                  icon: const Icon(Icons.rotate_right),
                  label: Text(_tilted ? 'Reset rotation' : 'Rotate'),
                ),
              ],
            ),
          ),
          _control(
            'Sigma: ${_sigma.toStringAsFixed(1)}',
            _sigma,
            20,
            (value) => setState(() => _sigma = value),
          ),
          _control(
            'Transition: ${(_transition * 100).round()}%',
            _transition,
            1,
            (value) => setState(() => _transition = value),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: Transform.rotate(
                angle: _tilted ? .12 : 0,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: FogEdgeBlur(
                    sigma: _sigma,
                    edgeIntensity: _transition,
                    edgeAlign: _edge,
                    fogEdgeChild: FogEdgeChild(
                      heightEdge: 120,
                      colorEdge: Colors.white.withValues(alpha: .4),
                      child: const Center(
                        child: Text(
                          'Sharp overlay',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    child: ListView.builder(
                      padding: EdgeInsets.zero,
                      itemCount: 30,
                      itemBuilder: (context, index) => _card(index),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _control(
    String label,
    double value,
    double maximum,
    ValueChanged<double> onChanged,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Row(
      children: [
        SizedBox(width: 116, child: Text(label)),
        Expanded(
          child: Slider(value: value, max: maximum, onChanged: onChanged),
        ),
      ],
    ),
  );

  Widget _card(int index) => Container(
    height: 150,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [
          Colors.primaries[index % Colors.primaries.length],
          Colors.primaries[(index + 3) % Colors.primaries.length],
        ],
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Card $index',
          style: const TextStyle(
            fontSize: 28,
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        const Spacer(),
        Row(
          children: [
            for (var i = 0; i < 20; i++)
              Expanded(
                child: Container(
                  height: 30,
                  color: i.isEven ? Colors.white : Colors.black,
                ),
              ),
          ],
        ),
      ],
    ),
  );
}
