import 'package:flutter/material.dart';

void main() {
  runApp(MaterialApp(
    home: Scaffold(
      body: Center(
        child: Container(
          width: 50,
          color: Colors.blue[100],
          child: Wrap(
            alignment: WrapAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.none,
                alignment: Alignment.centerRight,
                child: Text('Temperature', softWrap: false),
              ),
              FittedBox(
                fit: BoxFit.none,
                alignment: Alignment.centerRight,
                child: Text('(LST)', softWrap: false),
              )
            ],
          ),
        ),
      ),
    ),
  ));
}
