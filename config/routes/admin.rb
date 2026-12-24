# rubocop:disable Metrics/BlockLength
namespace :admin do
  get "/", to: "overview#index"
  get "/stats", to: "overview#stats"

  authenticate :user, ->(user) { user.tech_admin? } do
    mount Blazer::Engine, at: "blazer"
    require "sidekiq/web"
    require "sidekiq_unique_jobs/web"
    require "sidekiq/cron/web"

    Sidekiq::Web.class_eval do
      use Rack::Protection, permitted_origins: [URL.url] # resolve Rack Protection HttpOrigin
    end

    mount Sidekiq::Web => "sidekiq"
    mount FieldTest::Engine, at: "abtests"
    get "abtests/experiments/:experiment_id/:goal", to: "/field_test/experiments#goal"

    flipper_ui = Flipper::UI.app(Flipper,
                                 { rack_protection: { except: %i[authenticity_token form_token json_csrf
                                                                 remote_token http_origin session_hijacking] } })
    mount flipper_ui, at: "feature_flags"
    mount PgHero::Engine, at: "pghero"
  end

  resources :organization_memberships, only: %i[update destroy create]
  resources :permissions, only: %i[index] do
    collection do
      post :grant
      delete :revoke
    end
  end
  resources :reactions, only: %i[update]
  resources :creator_settings, only: %i[create new]

  namespace :settings do
    resources :authentications, only: [:create]
    resources :campaigns, only: [:create]
    resources :communities, only: [:create]
    resources :email_digests, only: [:create]
    resources :general_settings, only: [:create]
    resources :mandatory_settings, only: [:create]
    resources :rate_limits, only: [:create]
    resources :smtp_settings, only: [:create]
    resources :user_experiences, only: [:create]
  end

  scope :member_manager do
    resources :users, only: %i[index show update destroy] do
      resources :email_messages, only: :show
      collection do
        get "export"
      end

      member do
        post "banish"
        patch "reputation_modifier"
        patch "max_score"
        patch "update_profile"
        patch "update_email"
        patch "update_avatar"
        post "export_data"
        post "full_delete"
        patch "user_status"
        post "add_tag_mod_role"
        post "merge"
        delete "remove_identity"
        post "send_email"
        patch "update_password"
        post "send_password_reset"
        post "verify_email_ownership"
        post "send_email_confirmation"
        post "confirm_email"
        post "confirm_pending_email"
        patch "unlock_access"
        post "unpublish_all_articles"
      end
    end

    resources :invitations, only: %i[index new create destroy] do
      member do
        post "resend"
      end
    end

    resources :gdpr_delete_requests, only: %i[index destroy]

    resources :bulk_assign_role, only: %i[index]
    post "/bulk_assign_role", to: "bulk_assign_role#assign_role"

    resources :favorites, only: %i[index]
  end

  scope :content_manager do
    resources :spaces, only: %i[index update]
    resources :articles, only: %i[index show update] do
      member do
        delete :unpin
        post :pin
        delete :unfavorite
      end
    end

    resources :badges, only: %i[index edit update new create] do
      resources :badge_automations, only: %i[index new create edit update destroy], controller: "badge_automations" do
        member do
          patch :toggle_enabled
        end
      end
    end
    resources :badge_achievements, only: %i[index destroy]
    get "/badge_achievements/award_badges", to: "badge_achievements#award"
    post "/badge_achievements/award_badges", to: "badge_achievements#award_badges"
    resources :comments, only: %i[index show] do
      member do
        delete :unfavorite
      end
    end
    resources :organizations, only: %i[index show destroy] do
      member do
        patch "update_name"
        patch "update_org_credits"
        patch "update_fully_trusted"
        patch "update_baseline_score"
        post "bulk_add_users"
      end
    end
    resources :emails
    resources :user_queries do
      member do
        post :test_execute
        patch :toggle_active
      end
      collection do
        post :validate
      end
    end
    resources :audience_segments do
      member do
        post :add_users
        delete :remove_user
        post :remove_users
        put :remove_users
      end
    end
    resources :read_only_database, only: [:show] do
      collection do
        post :test_connection
        post :reset_pool
      end
    end
    resources :podcasts, only: %i[index edit update destroy] do
      member do
        post :fetch
        post :add_owner
      end
    end
    resources :tags, only: %i[index new create update edit] do
      resource :moderator, only: %i[create destroy], module: "tags"
    end
    resources :surveys
    resources :events do
      member do
        patch :end_broadcast
        get :fork
      end
    end
    # Fork-only: community votings ("Гра року") and their game catalog.
    resources :votings do
      member do
        get :results
        get :slides
        patch :publish_results
        patch :republish_results
        patch :unpublish_results
        post :clone
      end
      resources :voting_ballots, path: "ballots", only: %i[index] do
        member do
          patch :disqualify
          patch :restore
        end
      end
      resources :voting_categories, path: "nominations", except: %i[index show] do
        member do
          patch :move
          post :copy_nominees
          post :merge_other_answer
        end
        resources :voting_nominees, path: "nominees", only: %i[create edit update destroy] do
          member { patch :move }
          collection { post :bulk_create }
        end
      end
    end
    resources :games, only: %i[index new create edit update destroy] do
      member { post :refresh }
      collection { get :search }
    end
    # Fork-only: game key giveaways. The fixed addresses come before the ids.
    resource :giveaway_settings, path: "giveaways/settings", only: %i[show update]
    resources :giveaway_events, path: "giveaways/log", only: %i[index]
    resources :giveaway_bans, path: "giveaways/bans", only: %i[index create destroy]
    resources :giveaway_awards, path: "giveaways/awards", only: %i[index show] do
      member do
        patch :approve
        patch :reject
        patch :mark_sent
        patch :revoke
        post :resend
        post :reveal
      end
    end
    resources :giveaways do
      member do
        patch :publish
        patch :cancel
        post :draw
      end
      resources :giveaway_events, path: "log", only: %i[index]
      resources :giveaway_awards, path: "awards", only: %i[create]
      resources :giveaway_participations, path: "members", only: %i[index] do
        collection do
          patch :block
          patch :unblock
        end
      end
      resources :giveaway_items, path: "prizes", only: %i[create edit update destroy] do
        collection do
          post :preview_import
          post :import
          post :find_pictures
          post :join
        end
      end
      resources :giveaway_units, path: "keys", only: %i[index destroy] do
        member do
          post :reveal
          patch :void
        end
        # POST, not GET: it answers with keys and writes to the log.
        collection { post :export }
      end
    end
    # Fork-only: Telegram autoposting of community articles.
    resources :social_autoposts, only: %i[index] do
      collection do
        patch :update_settings
        post :check_bot
        post :refresh_queue
        post :add_item
      end
    end
    resources :social_autopost_items, only: %i[update destroy] do
      member do
        post :post_now
        patch :move_top
        patch :skip
        patch :requeue
      end
    end
  end

  scope :customization do
    # We renamed the controller but don't want to change the route (yet)
    resource :config, controller: "settings"
    resources :billboards
    resources :billboard_placement_area_configs, only: %i[index edit update]
    resources :html_variants, only: %i[index edit update new create show destroy]
    resources :navigation_links, only: %i[index update create destroy]
    resources :pages, only: %i[index new create edit update destroy]
    resources :page_templates, only: %i[index show new create edit update destroy]
    resources :profile_field_groups, only: %i[update create destroy]
    resources :profile_fields, only: %i[index update create destroy]
    resources :subforems, only: %i[index new create edit update show] do
      resource :moderator, only: %i[create destroy], module: "subforem_moderators"
      resources :community_bots, only: %i[index new create show destroy] do
        resources :scheduled_automations, only: %i[index show new create edit update destroy] do
          member do
            patch :toggle_enabled
          end
        end
      end
    end
    resources :request_redirects
  end

  scope :moderation do
    resources :flag_appeals, only: %i[index show update]
    resources :feedback_messages, only: %i[index show]
    resources :reports, only: %i[index show], controller: "feedback_messages" do
      collection do
        post "send_email"
        post "create_note"
        post "save_status"
        get "flag_reactions"
      end
    end
    resources :mods, only: %i[index update]
    resources :moderator_actions, only: %i[index]
    resources :privileged_reactions, only: %i[index]
    resources :blocked_email_domains, only: %i[index new create destroy]
    resources :linked_domains, only: %i[index edit update] do
      patch :spam_threshold, on: :collection, action: :update_spam_threshold
    end
  end

  scope :advanced do
    resources :broadcasts
    resources :response_templates, only: %i[index new edit create update destroy]
    resources :tools, only: %i[index create] do
      collection do
        post "bust_cache"
        post "regenerate_social_images"
        get "feed_playground"
        post "feed_playground"
        post "recalculate_reputation"
        post "resave_published_articles"
        post "monthly_top_users_awards", to: "tools#update_monthly_top_users_awards"
        post "top_articles_digest/test_publish", to: "tools#publish_top_articles_digest_test", as: :top_articles_digest_test_publish
        post "top_articles_digest/test_badges", to: "tools#award_top_articles_digest_badges", as: :top_articles_digest_test_badges
      end
    end

    resources :extensions, only: %i[index] do
      collection do
        post "toggle", to: "extensions#toggle"
      end
    end

    # We do not expose the Data Update Scripts to all Forems by default.
    constraints(->(_request) { FeatureFlag.enabled?(:data_update_scripts) }) do
      resources :data_update_scripts, only: %i[index show] do
        member do
          post :force_run
        end
      end
    end
  end

  scope :apps do
    resources :consumer_apps, only: %i[index new create edit update destroy]
    resources :welcome, only: %i[index create]
  end
end
# rubocop:enable Metrics/BlockLength
