module Giveaways
  # Renders posts and comments with the card of a giveaway again after its title or
  # picture has changed: the old picture is deleted, and the card would stay without one.
  class RefreshEmbedsWorker
    include Sidekiq::Job

    sidekiq_options queue: :low_priority, retry: 5, lock: :until_executing, on_conflict: :replace

    def perform(giveaway_id)
      giveaway = Giveaway.find_by(id: giveaway_id)
      return unless giveaway

      GiveawayTag.references(giveaway.slug).distinct.pluck(:record_type, :record_id).each do |type, id|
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
      comment.update_column(:processed_html, comment.processed_html)
      # Pages of posts keep whole threads in the Rails cache, by the first comment's time.
      comment.__send__(:expire_root_fragment)
      comment.__send__(:bust_cache)
    end
  end
end
