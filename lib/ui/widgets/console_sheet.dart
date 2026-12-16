import 'package:flutter/material.dart';

class ConsoleSheet extends StatelessWidget {
  const ConsoleSheet({
    super.key,
    required this.title,
    required this.children,
    this.controller,
    this.action,
    this.closeButton,
  });

  final String title;
  final List<Widget> children;
  final ScrollController? controller;
  final Widget? action, closeButton;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  ?action,
                  closeButton ??
                      CloseButton(onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}
