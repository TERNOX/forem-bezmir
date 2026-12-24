module Giveaways
  # Renders posts and comments with the card of a giveaway again after its title,
  # picture or address has changed, or after it was deleted: the card would stay with
  # a picture or a link that is gone. By slug, because that is what the posts have.
  class RefreshEmbedsWorker
    include Sidekiq::Job

    sidekiq_options queue: :low_priority, retry: 5, lock: :until_executing, on_conflict: :replace

    def perform(slug)
      GiveawayTag.references(slug).distinct.pluck(:record_type, :record_id).each do |type, id|
        case type
        when "Article" then refresh_article(Article.find_by(id: id))
        when "Comment" then refresh_comment(Comment.find_by(id: id))
        end
      end
    end

    private

    def refresh_article(article)
      return unless article

      article.evaluate_and_update_column_from_markdown
      article.async_bust
    end

    def refresh_comment(comment)
      return unless comment

      comment.__send__(:evaluate_markdown)
      # Three places keep a copy, by the time of the comment or of the first one in its
      # thread: notifications, their cached HTML and the cached threads under posts.
      comment.update_columns(processed_html: comment.processed_html, updated_at: Time.current)
      Notification.update_notifications(comment)
      comment.__send__(:expire_root_fragment)
      comment.__send__(:bust_cache)
    end
  end
end
