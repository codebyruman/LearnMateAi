
import 'package:flutter/material.dart';
import '../../widgets/action_card.dart';
import '../../widgets/activity_card.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  // Temporary action until we connect real features
  void showComingSoon(BuildContext context, String feature) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$feature is coming soon!'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [

                // Welcome section
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Welcome back 👋',
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'What would you like to learn today?',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium,
                          ),
                        ],
                      ),
                    ),
                    const CircleAvatar(
                      radius: 25,
                      child: Icon(Icons.person_outline),
                    ),
                  ],
                ),

                const SizedBox(height: 32),

                // AI Study Assistant card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [
                        Color(0xFF8B5CF6),
                        Color(0xFF4F46E5),
                        Color(0xFF2563EB),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.auto_awesome,
                        color: Colors.white,
                        size: 32,
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Your AI Study Assistant',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Learn smarter, not harder. '
                            'Summarize notes, ask questions '
                            'and prepare for exams with AI.',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 24),
                      ElevatedButton.icon(
                        onPressed: () {
                          showComingSoon(context, 'AI Assistant');
                        },
                        icon: const Icon(
                          Icons.arrow_forward_rounded,
                        ),
                        label: const Text('Start Learning'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF6D28D9),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 32),

                // Quick Actions heading
                const Text(
                  'Quick Actions',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                const SizedBox(height: 16),

                // Quick Actions grid
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                  childAspectRatio: 1.05,
                  children: [
                    ActionCard(
                      title: 'Summarize PDF',
                      subtitle: 'Turn notes into short summaries',
                      icon: Icons.picture_as_pdf_rounded,
                      color: const Color(0xFFEF4444),
                      onTap: () {
                        showComingSoon(context, 'PDF Summarizer');
                      },
                    ),

                    ActionCard(
                      title: 'Ask AI',
                      subtitle: 'Get answers to your questions',
                      icon: Icons.chat_bubble_outline_rounded,
                      color: const Color(0xFF38BDA9),
                      onTap: () {
                        showComingSoon(context, 'Ask AI');
                      },
                    ),

                    ActionCard(
                      title: 'Generate Quiz',
                      subtitle: 'Test your knowledge',
                      icon: Icons.psychology_alt_rounded,
                      color: const Color(0xFFFBBF24),
                      onTap: () {
                        showComingSoon(context, 'Quiz Generator');
                      },
                    ),
                  ],
                ),

                const SizedBox(height: 32),

// Recent Activity heading
                const Text(
                  'Recent Activity',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                const SizedBox(height: 16),

// Recent activity cards
                ActivityCard(
                  title: 'Java Programming Notes',
                  subtitle: 'PDF Summary',
                  time: 'Recently studied',
                  icon: Icons.picture_as_pdf_rounded,
                  color: const Color(0xFFA78BFA),
                  onTap: () {
                    showComingSoon(context, 'Java Notes');
                  },
                ),

                const SizedBox(height: 12),

                ActivityCard(
                  title: 'Python Fundamentals',
                  subtitle: 'Quiz Completed',
                  time: 'Recently completed',
                  icon: Icons.quiz_rounded,
                  color: const Color(0xFF38BDF8),
                  onTap: () {
                    showComingSoon(context, 'Python Quiz');
                  },
                ),

                const SizedBox(height: 12),

                ActivityCard(
                  title: 'Data Structures',
                  subtitle: 'AI Conversation',
                  time: 'Recently discussed',
                  icon: Icons.chat_rounded,
                  color: const Color(0xFFFBBF24),
                  onTap: () {
                    showComingSoon(context, 'Data Structures');
                  },
                ),

              ],
            ),
          ),
        ),
      ),
    );
  }
}
