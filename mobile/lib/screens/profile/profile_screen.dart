
import 'package:flutter/material.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [

              const Text(
                'My Profile',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 28),

              // Profile header
              Center(
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            Color(0xFF8B5CF6),
                            Color(0xFF38BDF8),
                          ],
                        ),
                      ),
                      child: const CircleAvatar(
                        radius: 45,
                        backgroundColor: Color(0xFF151827),
                        child: Icon(
                          Icons.person_rounded,
                          size: 50,
                          color: Color(0xFFA78BFA),
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    const Text(
                      'Student Name',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 6),

                    const Text(
                      'student@example.com',
                      style: TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 32),

              // Learning statistics
              const Text(
                'Learning Statistics',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 16),

              Row(
                children: [
                  Expanded(
                    child: buildStatCard(
                      Icons.folder_rounded,
                      '0',
                      'Documents',
                      const Color(0xFFA78BFA),
                    ),
                  ),

                  const SizedBox(width: 12),

                  Expanded(
                    child: buildStatCard(
                      Icons.quiz_rounded,
                      '0',
                      'Quizzes',
                      const Color(0xFF38BDF8),
                    ),
                  ),

                  const SizedBox(width: 12),

                  Expanded(
                    child: buildStatCard(
                      Icons.local_fire_department_rounded,
                      '0',
                      'Day Streak',
                      const Color(0xFFFBBF24),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 32),

              const Text(
                'Account Settings',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 12),

              buildSettingTile(
                Icons.person_outline_rounded,
                'Edit Profile',
                'Update your personal information',
              ),

              buildSettingTile(
                Icons.notifications_none_rounded,
                'Notifications',
                'Manage your notifications',
              ),

              buildSettingTile(
                Icons.dark_mode_outlined,
                'Appearance',
                'Customize your app theme',
              ),

              buildSettingTile(
                Icons.info_outline_rounded,
                'About LearnMate AI',
                'Learn more about the application',
              ),

              const SizedBox(height: 24),

              // Logout button
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Logout will be available soon!',
                        ),
                      ),
                    );
                  },
                  icon: const Icon(
                    Icons.logout_rounded,
                    color: Colors.redAccent,
                  ),
                  label: const Text(
                    'Log Out',
                    style: TextStyle(
                      color: Colors.redAccent,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.all(16),
                    side: const BorderSide(
                      color: Colors.redAccent,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Reusable statistics card
  Widget buildStatCard(
      IconData icon,
      String value,
      String label,
      Color color,
      ) {
    return Container(
      padding: const EdgeInsets.symmetric(
        vertical: 18,
        horizontal: 8,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF151827),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 25),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF94A3B8),
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }

  // Reusable settings tile
  Widget buildSettingTile(
      IconData icon,
      String title,
      String subtitle,
      ) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 4,
        vertical: 4,
      ),
      leading: Icon(
        icon,
        color: const Color(0xFFA78BFA),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(
          color: Color(0xFF94A3B8),
          fontSize: 12,
        ),
      ),
      trailing: const Icon(
        Icons.arrow_forward_ios_rounded,
        size: 15,
        color: Color(0xFF64748B),
      ),
    );
  }
}
