export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[];

export type Database = {
  public: {
    Tables: {
      batch_messages: {
        Row: {
          batch_id: string;
          content: string;
          created_at: string;
          created_by: string | null;
          id: string;
          title: string;
          updated_at: string;
        };
        ComputedFields: never;
        Insert: {
          batch_id: string;
          content: string;
          created_at?: string;
          created_by?: string | null;
          id?: string;
          title: string;
          updated_at?: string;
        };
        Update: {
          batch_id?: string;
          content?: string;
          created_at?: string;
          created_by?: string | null;
          id?: string;
          title?: string;
          updated_at?: string;
        };
        Relationships: [];
      };
      claude_prompt_history: {
        Row: {
          assigned_on: string;
          completed_at: string | null;
          created_at: string;
          prompt_id: number;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          assigned_on: string;
          completed_at?: string | null;
          created_at?: string;
          prompt_id: number;
          user_id: string;
        };
        Update: {
          assigned_on?: string;
          completed_at?: string | null;
          created_at?: string;
          prompt_id?: number;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "claude_prompt_history_prompt_id_fkey";
            columns: ["prompt_id"];
            isOneToOne: false;
            referencedRelation: "claude_prompts";
            referencedColumns: ["id"];
          },
        ];
      };
      claude_prompts: {
        Row: {
          category: string;
          created_at: string;
          id: number;
          is_active: boolean;
          objective: string;
          prompt: string;
          slug: string;
          title: string;
        };
        ComputedFields: never;
        Insert: {
          category: string;
          created_at?: string;
          id: number;
          is_active?: boolean;
          objective: string;
          prompt: string;
          slug: string;
          title: string;
        };
        Update: {
          category?: string;
          created_at?: string;
          id?: number;
          is_active?: boolean;
          objective?: string;
          prompt?: string;
          slug?: string;
          title?: string;
        };
        Relationships: [];
      };
      dsa_daily_assignments: {
        Row: {
          assigned_on: string;
          created_at: string;
          position: number;
          problem_id: number;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          assigned_on: string;
          created_at?: string;
          position: number;
          problem_id: number;
          user_id: string;
        };
        Update: {
          assigned_on?: string;
          created_at?: string;
          position?: number;
          problem_id?: number;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "dsa_daily_assignments_problem_id_fkey";
            columns: ["problem_id"];
            isOneToOne: false;
            referencedRelation: "dsa_problems";
            referencedColumns: ["id"];
          },
        ];
      };
      dsa_problems: {
        Row: {
          codeforces_url: string | null;
          codingninjas_url: string | null;
          created_at: string;
          difficulty: string;
          gfg_url: string | null;
          id: number;
          lecture_no: number;
          lecture_title: string;
          leetcode_url: string | null;
          primary_url: string | null;
          step_no: number;
          step_title: string;
          title: string;
          youtube_url: string | null;
        };
        ComputedFields: never;
        Insert: {
          codeforces_url?: string | null;
          codingninjas_url?: string | null;
          created_at?: string;
          difficulty: string;
          gfg_url?: string | null;
          id: number;
          lecture_no: number;
          lecture_title: string;
          leetcode_url?: string | null;
          primary_url?: string | null;
          step_no: number;
          step_title: string;
          title: string;
          youtube_url?: string | null;
        };
        Update: {
          codeforces_url?: string | null;
          codingninjas_url?: string | null;
          created_at?: string;
          difficulty?: string;
          gfg_url?: string | null;
          id?: number;
          lecture_no?: number;
          lecture_title?: string;
          leetcode_url?: string | null;
          primary_url?: string | null;
          step_no?: number;
          step_title?: string;
          title?: string;
          youtube_url?: string | null;
        };
        Relationships: [];
      };
      dsa_progress: {
        Row: {
          created_at: string;
          problem_id: number;
          solved_at: string | null;
          status: string;
          updated_at: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          problem_id: number;
          solved_at?: string | null;
          status?: string;
          updated_at?: string;
          user_id: string;
        };
        Update: {
          created_at?: string;
          problem_id?: number;
          solved_at?: string | null;
          status?: string;
          updated_at?: string;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "dsa_progress_problem_id_fkey";
            columns: ["problem_id"];
            isOneToOne: false;
            referencedRelation: "dsa_problems";
            referencedColumns: ["id"];
          },
        ];
      };
      notification_preferences: {
        Row: {
          claude_days: number[];
          claude_enabled: boolean;
          claude_time: string;
          created_at: string;
          daily_dsa_target: number;
          dsa_days: number[];
          dsa_enabled: boolean;
          dsa_time: string;
          notifications_enabled: boolean;
          timezone: string;
          updated_at: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          claude_days?: number[];
          claude_enabled?: boolean;
          claude_time?: string;
          created_at?: string;
          daily_dsa_target?: number;
          dsa_days?: number[];
          dsa_enabled?: boolean;
          dsa_time?: string;
          notifications_enabled?: boolean;
          timezone?: string;
          updated_at?: string;
          user_id: string;
        };
        Update: {
          claude_days?: number[];
          claude_enabled?: boolean;
          claude_time?: string;
          created_at?: string;
          daily_dsa_target?: number;
          dsa_days?: number[];
          dsa_enabled?: boolean;
          dsa_time?: string;
          notifications_enabled?: boolean;
          timezone?: string;
          updated_at?: string;
          user_id?: string;
        };
        Relationships: [];
      };
      push_subscriptions: {
        Row: {
          auth: string;
          created_at: string;
          endpoint: string;
          failure_count: number;
          id: string;
          last_success_at: string | null;
          p256dh: string;
          user_agent: string | null;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          auth: string;
          created_at?: string;
          endpoint: string;
          failure_count?: number;
          id?: string;
          last_success_at?: string | null;
          p256dh: string;
          user_agent?: string | null;
          user_id: string;
        };
        Update: {
          auth?: string;
          created_at?: string;
          endpoint?: string;
          failure_count?: number;
          id?: string;
          last_success_at?: string | null;
          p256dh?: string;
          user_agent?: string | null;
          user_id?: string;
        };
        Relationships: [];
      };
      registered_students: {
        Row: {
          batch_id: string;
          created_at: string;
          email: string | null;
          id: string;
          mobile_number: string | null;
          registration_number: string;
          student_name: string;
          updated_at: string;
          user_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          batch_id: string;
          created_at?: string;
          email?: string | null;
          id?: string;
          mobile_number?: string | null;
          registration_number: string;
          student_name: string;
          updated_at?: string;
          user_id?: string | null;
        };
        Update: {
          batch_id?: string;
          created_at?: string;
          email?: string | null;
          id?: string;
          mobile_number?: string | null;
          registration_number?: string;
          student_name?: string;
          updated_at?: string;
          user_id?: string | null;
        };
        Relationships: [];
      };
      reminder_dispatches: {
        Row: {
          created_at: string;
          delivered_count: number;
          error: string | null;
          finished_at: string | null;
          id: number;
          kind: string;
          local_date: string;
          scheduled_time: string;
          status: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          delivered_count?: number;
          error?: string | null;
          finished_at?: string | null;
          id?: never;
          kind: string;
          local_date: string;
          scheduled_time: string;
          status?: string;
          user_id: string;
        };
        Update: {
          created_at?: string;
          delivered_count?: number;
          error?: string | null;
          finished_at?: string | null;
          id?: never;
          kind?: string;
          local_date?: string;
          scheduled_time?: string;
          status?: string;
          user_id?: string;
        };
        Relationships: [];
      };
      user_roles: {
        Row: {
          id: string;
          role: Database["public"]["Enums"]["app_role"];
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          id?: string;
          role: Database["public"]["Enums"]["app_role"];
          user_id: string;
        };
        Update: {
          id?: string;
          role?: Database["public"]["Enums"]["app_role"];
          user_id?: string;
        };
        Relationships: [];
      };
    };
    Views: {
      [_ in never]: never;
    };
    Functions: {
      assign_daily_dsa_for: {
        Args: { p_date: string; p_user: string };
        Returns: undefined;
      };
      assign_daily_prompt_for: {
        Args: { p_date: string; p_user: string };
        Returns: undefined;
      };
      due_reminders: {
        Args: { p_now?: string };
        Returns: {
          kind: string;
          local_date: string;
          scheduled_time: string;
          user_id: string;
        }[];
      };
      get_productivity_stats: {
        Args: Record<PropertyKey, never>;
        Returns: Json;
      };
      get_today_dsa: {
        Args: Record<PropertyKey, never>;
        Returns: {
          assigned_on: string;
          position: number;
          problem_id: number;
          solved_at: string;
          status: string;
        }[];
      };
      get_today_prompt: {
        Args: Record<PropertyKey, never>;
        Returns: {
          assigned_on: string;
          completed_at: string;
          prompt_id: number;
        }[];
      };
      get_user_batch_id: { Args: { _user_id: string }; Returns: string };
      has_role: {
        Args: {
          _role: Database["public"]["Enums"]["app_role"];
          _user_id: string;
        };
        Returns: boolean;
      };
      is_registration_number_available: {
        Args: { _registration_number: string };
        Returns: boolean;
      };
      register_push_subscription: {
        Args: {
          p_auth: string;
          p_endpoint: string;
          p_p256dh: string;
          p_user_agent?: string;
        };
        Returns: string;
      };
      user_local_date: { Args: { p_user: string }; Returns: string };
      user_timezone: { Args: { p_user: string }; Returns: string };
    };
    Enums: {
      app_role: "admin" | "student";
    };
    CompositeTypes: {
      [_ in never]: never;
    };
  };
};

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">;

type DefaultSchema = DatabaseWithoutInternals[Extract<
  keyof Database,
  "public"
>];

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R;
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R;
      }
      ? R
      : never
    : never;

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I;
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I;
      }
      ? I
      : never
    : never;

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U;
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U;
      }
      ? U
      : never
    : never;

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never;

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never;

export const Constants = {
  public: {
    Enums: {
      app_role: ["admin", "student"],
    },
  },
} as const;
